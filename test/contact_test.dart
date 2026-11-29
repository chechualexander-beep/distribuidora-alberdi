import 'dart:convert';

import 'package:distribuidora_alberdi/core/app_config.dart';
import 'package:distribuidora_alberdi/features/contacts/contact_data.dart';
import 'package:distribuidora_alberdi/features/contacts/contact_today_page.dart';
import 'package:distribuidora_alberdi/features/contacts/group_send_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'helpers/outbox_fixture.dart';

const lunes = '2026-11-30';

Map<String, dynamic> cliente(String id, String nombre,
        {int? dia, String modo = 'preventa', String? zona, String? tel = '3814111222', String? duenio, List<String> hecho = const []}) =>
    {
      'id': id,
      'nombre_comercio': nombre,
      'propietario': duenio,
      'telefono': tel,
      'zona': zona,
      'dia_visita': dia,
      'modo_venta': modo,
      'preventista_id': 'u1',
      'preventista': 'Martín',
      'ultimo_pedido': '2026-11-23T12:00:00Z',
      'hecho': hecho,
      'tiene_catalogo': true,
    };

void main() {
  setUp(() => activateAppConfig(fixtureConfig()));

  final hoy = DateTime(2026, 11, 30); // lunes
  final juan = ContactClient.fromJson(cliente('c1', 'Almacén Don Pedro', dia: 1, zona: 'Leales', duenio: 'Juan Pérez'));

  test('el mensaje se completa con el nombre, la zona, cuándo y el enlace', () {
    final texto = renderMessage(
      'Hola {nombre}! {cuando} pasamos por {zona}. Te dejo el catálogo: {enlace}\nSi querés, armá tu pedido.',
      juan,
      today: hoy,
      link: 'https://x.test/#token=abc',
    );
    expect(texto, 'Hola Juan! Hoy pasamos por Leales. Te dejo el catálogo: https://x.test/#token=abc\nSi querés, armá tu pedido.');
  });

  test('sin catálogo se saca la oración del enlace', () {
    final texto = renderMessage(
      'Hola {nombre}! {cuando} pasamos por {zona}. Te dejo el catálogo: {enlace}\nSi querés, armá tu pedido.',
      juan,
      today: hoy,
    );
    expect(texto, 'Hola Juan! Hoy pasamos por Leales.\nSi querés, armá tu pedido.');
  });

  test('cuándo: hoy, mañana, el día, o esta semana', () {
    expect(whenText(1, hoy), 'Hoy');
    expect(whenText(2, hoy), 'Mañana');
    expect(whenText(4, hoy), 'El jueves');
    expect(whenText(null, hoy), 'Esta semana');
    final sinDuenio = ContactClient.fromJson(cliente('c2', 'Kiosco La Esquina'));
    expect(greetingName(sinDuenio), 'Kiosco La Esquina');
    expect(renderMessage('{zona}', sinDuenio, today: hoy), 'tu zona');
  });

  test('la lista del día cuenta lo que falta', () {
    final day = ContactDay.fromJson({
      'hoy': lunes,
      'manana': '2026-12-01',
      'visitar': [cliente('c1', 'A', dia: 1, hecho: ['enviado']), cliente('c2', 'B', dia: 1)],
      'avisar': [cliente('c3', 'C', dia: 2, modo: 'venta_directa')],
      'sin_dia': 4,
    });
    expect(day.pending, 2);
    expect(day.withoutDay, 4);
    expect(day.notify.single.saleMode, 'venta_directa');
    expect(day.visit.first.sent, isTrue);
  });

  test('grupo por día, por zona y solo venta directa', () {
    final todos = [
      ContactClient.fromJson(cliente('a', 'Uno', dia: 2, zona: 'Ranchillos', modo: 'venta_directa')),
      ContactClient.fromJson(cliente('b', 'Dos', dia: 2, zona: 'San Andrés')),
      ContactClient.fromJson(cliente('c', 'Tres', dia: 3, zona: 'ranchillos', modo: 'mixta')),
    ];
    expect(clientsOfGroup(todos, by: GroupBy.day, days: {2}).map((c) => c.id), ['b', 'a']);
    expect(clientsOfGroup(todos, by: GroupBy.zone, zones: {'Ranchillos'}).map((c) => c.id), ['c', 'a']);
    expect(clientsOfGroup(todos, by: GroupBy.day, days: {2, 3}, onlyDirect: true).map((c) => c.id), ['c', 'a']);
  });

  testWidgets('Enviar abre WhatsApp con el catálogo propio y marca "enviado"', (tester) async {
    final llamadas = <String>[];
    final red = MockClient((request) async {
      final ruta = request.url.path;
      llamadas.add(ruta.split('/').last);
      Object body;
      if (ruta.endsWith('/contactar_dia')) {
        body = {
          'hoy': lunes,
          'manana': '2026-12-01',
          'visitar': [cliente('c1', 'Almacén Don Pedro', dia: 1, zona: 'Leales', duenio: 'Juan Pérez')],
          'avisar': [cliente('c3', 'Super Ranchillos', dia: 2, zona: 'Ranchillos', modo: 'venta_directa', tel: null)],
          'sin_dia': 2,
        };
      } else if (ruta.endsWith('/mensajes_listar')) {
        body = [
          {
            'id': 'm1',
            'nombre': 'Aviso de visita',
            'texto': 'Hola {nombre}! {cuando} pasamos por {zona}. Te dejo el catálogo: {enlace}',
            'de_la_app': true,
          },
        ];
      } else if (ruta.endsWith('/contactar_catalogos_generales')) {
        body = [];
      } else if (ruta.endsWith('/contactar_enlace_cliente')) {
        body = {'token': 'tok123', 'vence_at': '2026-12-01T20:00:00Z', 'nuevo': false};
      } else if (ruta.endsWith('/contactar_marcar')) {
        return http.Response('', 204);
      } else {
        return http.Response('no', 404);
      }
      return http.Response(jsonEncode(body), 200, headers: {'content-type': 'application/json'});
    });
    final c = SupabaseClient(fixtureUrl, 'fixture-public-key', httpClient: red,
        authOptions: const AuthClientOptions(autoRefreshToken: false));
    addTearDown(c.dispose);
    final abiertos = <Uri>[];
    await tester.pumpWidget(MaterialApp(
      home: ContactTodayPage(isAdmin: true, client: c, launch: (uri) async {
        abiertos.add(uri);
        return true;
      }),
    ));
    await tester.pumpAndSettle();

    expect(find.text('Almacén Don Pedro'), findsOneWidget);
    expect(find.text('Super Ranchillos'), findsOneWidget);
    expect(find.text('sin celular'), findsOneWidget);
    expect(find.textContaining('2 clientes no tienen día de visita'), findsOneWidget);

    await tester.tap(find.byKey(const Key('enviar-c1')));
    await tester.pumpAndSettle();
    final texto = abiertos.single.queryParameters['text']!;
    expect(abiertos.single.path, '/5493814111222');
    expect(texto, startsWith('Hola Juan! Hoy pasamos por Leales. Te dejo el catálogo: '));
    expect(texto, endsWith('#token=tok123'));
    expect(llamadas, containsAllInOrder(['contactar_enlace_cliente', 'contactar_marcar']));
    expect(find.text(' Enviado'), findsOneWidget);
    expect(find.text('Faltan 1'), findsOneWidget);
  });
}
