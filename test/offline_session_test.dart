import 'dart:convert';
import 'dart:io';

import 'package:distribuidora_alberdi/core/app_config.dart';
import 'package:distribuidora_alberdi/core/network_status.dart';
import 'package:distribuidora_alberdi/core/offline_cache.dart';
import 'package:distribuidora_alberdi/core/offline_queries.dart';
import 'package:distribuidora_alberdi/core/offline_session.dart';
import 'package:distribuidora_alberdi/features/desktop/desktop_home.dart' show OfflineReadyLine;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'helpers/outbox_fixture.dart';

String token(String sub, int exp) {
  String part(Object v) => base64Url.encode(utf8.encode(jsonEncode(v))).replaceAll('=', '');
  return '${part({'alg': 'HS256'})}.${part({'sub': sub, 'exp': exp})}.firma';
}

int ahora() => DateTime.now().millisecondsSinceEpoch ~/ 1000;

String sesion(int exp) => jsonEncode({
  'access_token': token('u-cris', exp),
  'refresh_token': 'r',
  'token_type': 'bearer',
  'expires_in': 3600,
  'expires_at': exp,
  'user': {
    'id': 'u-cris',
    'aud': 'authenticated',
    'role': 'authenticated',
    'app_metadata': {},
    'user_metadata': {},
    'created_at': '2026-01-01T00:00:00Z',
  },
});

void main() {
  late Directory dir;
  late OfflineCache cache;
  setUp(() async {
    activateAppConfig(fixtureConfig());
    SharedPreferences.setMockInitialValues({});
    dir = await Directory.systemTemp.createTemp('sesion-alberdi-');
    cache = await OfflineCache.open(dir.path);
    connectionProblem.value = false;
    showingCachedSince.value = null;
    reiniciarSesionSinConexion();
  });
  tearDown(() async {
    reiniciarSesionSinConexion();
    connectionProblem.value = false;
    showingCachedSince.value = null;
    await dir.delete(recursive: true);
  });

  test('lee el vencimiento real del permiso', () {
    final s = Session.fromJson(jsonDecode(sesion(1800000000)) as Map<String, dynamic>)!;
    expect(vencimientoReal(s), 1800000000);
  });

  test('distingue un corte de red de un permiso rechazado', () {
    expect(esErrorDeRed(AuthRetryableFetchException()), isTrue);
    expect(esErrorDeRed(const SocketException('sin red')), isTrue);
    expect(esErrorDeRed(http.ClientException('sin red')), isTrue);
    expect(esErrorDeRed(AuthApiException('Invalid Refresh Token', statusCode: '400')), isFalse);
  });

  test('abre sin internet con el permiso vencido: estira la sesión y lee lo guardado', () async {
    var online = true;
    final red = MockClient((request) async {
      if (!online) throw http.ClientException('sin red');
      if (request.url.path.endsWith('/usuarios')) {
        return http.Response(
          jsonEncode({'nombre': 'Cristian', 'apellido': '', 'rol': 'administrador', 'activo': true}),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      return http.Response('no', 404);
    });

    // 1) Con internet: se usa la app y queda la copia del perfil.
    final antes = SupabaseClient(
      fixtureUrl,
      'fixture-public-key',
      authOptions: const AuthClientOptions(autoRefreshToken: false),
      httpClient: ResilientHttpClient(red, cache: () => cache),
    );
    addTearDown(antes.dispose);
    await antes.auth.setInitialSession(sesion(ahora() + 3600));
    expect((await consultarPerfilInicio(antes, 'u-cris'))['nombre'], 'Cristian');

    // 2) Al otro día, sin internet: el permiso (de una hora) ya venció.
    online = false;
    final despues = SupabaseClient(
      fixtureUrl,
      'fixture-public-key',
      httpClient: ResilientHttpClient(red, cache: () => cache),
    );
    addTearDown(despues.dispose);
    await despues.auth.setInitialSession(sesion(ahora() - 7200));
    expect(despues.auth.currentSession!.isExpired, isTrue);

    await asegurarSesion(despues.auth, espera: const Duration(milliseconds: 300));
    expect(sesionSinConexion.value, isTrue);
    expect(despues.auth.currentSession!.isExpired, isFalse);
    final perfil = await consultarPerfilInicio(despues, 'u-cris');
    expect(perfil['rol'], 'administrador');
    expect(showingCachedSince.value, isNotNull);
  });

  test('con el permiso vigente no toca nada', () async {
    final client = SupabaseClient(
      fixtureUrl,
      'fixture-public-key',
      authOptions: const AuthClientOptions(autoRefreshToken: false),
      httpClient: MockClient((_) async => throw http.ClientException('no debería llamar')),
    );
    addTearDown(client.dispose);
    final exp = ahora() + 3600;
    await client.auth.setInitialSession(sesion(exp));
    await asegurarSesion(client.auth, espera: const Duration(milliseconds: 300));
    expect(sesionSinConexion.value, isFalse);
    expect(client.auth.currentSession!.expiresAt, exp);
  });

  test('el perfil queda guardado en el equipo', () async {
    await guardarPerfil('u-cris', {'nombre': 'Cristian', 'apellido': 'A', 'rol': 'administrador', 'activo': true, 'otro': 1});
    final p = await leerPerfilGuardado('u-cris');
    expect(p, {'nombre': 'Cristian', 'apellido': 'A', 'rol': 'administrador', 'activo': true});
    expect(await leerPerfilGuardado('otra'), isNull);
  });

  testWidgets('la PC avisa si está lista para trabajar sin internet', (tester) async {
    preparacionEquipo.value = null;
    await tester.pumpWidget(const MaterialApp(home: Scaffold(body: OfflineReadyLine())));
    expect(find.byKey(const Key('equipo-sin-conexion')), findsNothing);
    preparacionEquipo.value = DateTime.now();
    await tester.pump();
    expect(find.textContaining('Listo para trabajar sin internet'), findsOneWidget);
    sesionSinConexion.value = true;
    await tester.pump();
    expect(find.textContaining('Sin internet: trabajando con los datos guardados hoy'), findsOneWidget);
    preparandoEquipo.value = true;
    await tester.pump();
    expect(find.textContaining('Guardando datos'), findsOneWidget);
    preparandoEquipo.value = false;
    sesionSinConexion.value = false;
    preparacionEquipo.value = null;
  });

  test('dado de baja, activo, o sin poder comprobarlo hace más de 3 días (solo preventistas)', () {
    final ahora = DateTime(2026, 12, 10, 12);
    expect(decidirVerificacion(activo: false, ahora: ahora, conLimite: true), ResultadoVerificacion.dadoDeBaja);
    expect(decidirVerificacion(bloqueado: true, ahora: ahora, conLimite: false), ResultadoVerificacion.dadoDeBaja);
    expect(decidirVerificacion(activo: true, ahora: ahora, conLimite: true), ResultadoVerificacion.activo);
    final hace4 = ahora.subtract(const Duration(days: 4));
    final hace2 = ahora.subtract(const Duration(days: 2));
    expect(decidirVerificacion(errorDeRed: true, ultimaVerificacion: hace4, ahora: ahora, conLimite: true),
        ResultadoVerificacion.sinVerificar);
    expect(decidirVerificacion(errorDeRed: true, ultimaVerificacion: hace2, ahora: ahora, conLimite: true),
        ResultadoVerificacion.sinCambios);
    // El administrador no tiene límite; un error que no es de red no bloquea.
    expect(decidirVerificacion(errorDeRed: true, ultimaVerificacion: hace4, ahora: ahora, conLimite: false),
        ResultadoVerificacion.sinCambios);
    expect(decidirVerificacion(ultimaVerificacion: hace4, ahora: ahora, conLimite: true), ResultadoVerificacion.sinCambios);
    expect(esUsuarioBloqueado(const AuthException('User is banned', code: 'user_banned')), isTrue);
    expect(esUsuarioBloqueado(const AuthException('Invalid login credentials')), isFalse);
  });
}
