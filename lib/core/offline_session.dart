import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart' show AppLifecycleListener;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'app_config.dart';
import 'network_status.dart';
import 'offline_queries.dart';

// Sesión sin conexión. El permiso de entrada dura una hora; al abrir la app sin internet ya está vencido y no
// se puede renovar. En ese caso la librería de Supabase cancela TODA consulta antes de salir (ni siquiera
// llega a la copia guardada), y la app no podía ni cargar el perfil. Acá, si no se puede renovar por falta
// de red (no por un permiso inválido), se "estira" la sesión solo en memoria para leer lo guardado, y se
// reintenta renovarla cada 30 segundos y apenas vuelve la conexión. Nada de esto se guarda en el equipo.

/// true mientras se trabaja con la sesión estirada (sin conexión con el servidor).
final sesionSinConexion = ValueNotifier<bool>(false);

Timer? _reintento;
bool _escuchando = false;

/// ¿Es un problema de red (y no un permiso inválido)?
bool esErrorDeRed(Object error) =>
    error is AuthRetryableFetchException ||
    error is TimeoutException ||
    error is SocketException ||
    error is HandshakeException ||
    error.toString().contains('SocketException') ||
    error.toString().contains('ClientException');

/// Vencimiento real del permiso (el "exp" que trae adentro), sin importar lo que diga la sesión en memoria.
@visibleForTesting
int? vencimientoReal(Session sesion) {
  try {
    final partes = sesion.accessToken.split('.');
    if (partes.length < 2) return null;
    final datos = jsonDecode(utf8.decode(base64Url.decode(base64Url.normalize(partes[1])))) as Map;
    return (datos['exp'] as num?)?.toInt();
  } catch (_) {
    return null;
  }
}

bool _vencida(Session sesion) {
  final exp = vencimientoReal(sesion) ?? sesion.expiresAt;
  if (exp == null) return false;
  return DateTime.now().millisecondsSinceEpoch ~/ 1000 >= exp - 10;
}

/// Antes de las primeras consultas (y cada 30 segundos): si el permiso venció, intenta renovarlo; sin red,
/// estira la sesión. Un permiso inválido (por ejemplo, la contraseña cambió) no se estira: sigue lo normal.
Future<void> asegurarSesion(GoTrueClient auth, {Duration espera = const Duration(seconds: 6)}) async {
  final sesion = auth.currentSession;
  if (sesion == null || sesionSinConexion.value || !_vencida(sesion)) return;
  // Si en memoria figuraba "vigente" pero el permiso real venció, se corrige para que la librería lo renueve.
  sesion.expiresAt = vencimientoReal(sesion) ?? sesion.expiresAt;
  try {
    await _refrescar(auth, espera);
  } catch (error) {
    if (esErrorDeRed(error)) {
      estirarSesion(auth);
    } else if (esUsuarioBloqueado(error)) {
      usuarioDadoDeBaja.value = true;
    }
  }
}

/// Renueva sin esperar más de [espera]. La librería sigue reintentando un rato por su cuenta;
/// ese resultado tardío se descarta acá para que no quede un error suelto.
Future<void> _refrescar(GoTrueClient auth, Duration espera) {
  final intento = auth.refreshSession();
  unawaited(intento.then<void>((_) {}, onError: (_) {}));
  return intento.timeout(espera);
}

Timer? _vigilancia;

/// Se llama una vez al abrir la app: revisa la sesión al instante y cada 30 segundos
/// (por si se corta internet con la app abierta y el permiso vence en el medio).
void vigilarSesion(GoTrueClient auth) {
  _vigilancia ??= Timer.periodic(const Duration(seconds: 30), (_) => asegurarSesion(auth));
}

/// Deja la sesión vigente en memoria por 12 horas y empieza a reintentar la renovación.
@visibleForTesting
void estirarSesion(GoTrueClient auth) {
  final sesion = auth.currentSession;
  if (sesion == null) return;
  sesion.expiresAt = DateTime.now().add(const Duration(hours: 12)).millisecondsSinceEpoch ~/ 1000;
  sesionSinConexion.value = true;
  _reintento ??= Timer.periodic(const Duration(seconds: 30), (_) => _renovar(auth));
  if (!_escuchando) {
    _escuchando = true;
    connectionProblem.addListener(() {
      if (!connectionProblem.value && sesionSinConexion.value) _renovar(auth);
    });
    // Si la librería logra renovar por su cuenta (o se cierra la sesión), se deja de estirar.
    auth.onAuthStateChange.listen(
      (estado) {
        if (estado.event == AuthChangeEvent.tokenRefreshed ||
            estado.event == AuthChangeEvent.signedIn ||
            estado.event == AuthChangeEvent.signedOut) {
          if (sesionSinConexion.value && !(auth.currentSession?.isExpired ?? false)) {
            _terminarSinConexion();
          }
        }
      },
      onError: (Object _) {},
    );
  }
}

bool _renovando = false;

Future<void> _renovar(GoTrueClient auth) async {
  if (_renovando || !sesionSinConexion.value) return;
  _renovando = true;
  try {
    await _refrescar(auth, const Duration(seconds: 10));
    _terminarSinConexion();
  } catch (_) {
    // Sigue sin conexión: se reintenta en 30 segundos. Si el servidor rechazó el permiso
    // (por ejemplo, cambió la contraseña), la librería cierra la sesión: se deja de estirar.
    if (auth.currentSession == null) _terminarSinConexion();
  } finally {
    _renovando = false;
  }
}

void _terminarSinConexion() {
  sesionSinConexion.value = false;
  _reintento?.cancel();
  _reintento = null;
}

/// Para las pruebas: deja todo como al abrir la app.
@visibleForTesting
void reiniciarSesionSinConexion() {
  _terminarSinConexion();
  _vigilancia?.cancel();
  _vigilancia = null;
  _renovando = false;
}

// Perfil (nombre y rol) guardado en el equipo: sin conexión, el inicio no necesita al servidor.
String _clavePerfil(String uid) => appConfig.localPreferenceKey('perfil_inicio_$uid');

Future<void> guardarPerfil(String uid, Map<String, dynamic> perfil) async {
  try {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _clavePerfil(uid),
      jsonEncode({
        for (final k in const ['nombre', 'apellido', 'rol', 'activo']) k: perfil[k],
      }),
    );
  } catch (_) {}
}

Future<void> borrarPerfilGuardado(String uid) async {
  try {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_clavePerfil(uid));
  } catch (_) {}
}

Future<Map<String, dynamic>?> leerPerfilGuardado(String uid) async {
  try {
    final prefs = await SharedPreferences.getInstance();
    final texto = prefs.getString(_clavePerfil(uid));
    return texto == null ? null : Map<String, dynamic>.from(jsonDecode(texto) as Map);
  } catch (_) {
    return null;
  }
}

/// Cuándo se guardaron por última vez en este equipo los datos para trabajar sin internet
/// (null: nunca o todavía no se leyó). `preparandoEquipo` es true mientras se están bajando.
final preparacionEquipo = ValueNotifier<DateTime?>(null);
final preparandoEquipo = ValueNotifier<bool>(false);

/// Lo que mira el administrador en la PC además de clientes y productos (plata y stock).
const _consultasAdministrador = <String, Map<String, dynamic>>{
  'fin_estado': {},
  'fin_sabado_estado': {},
  'fin_sueldo_estado': {},
  'stock_estado': {},
  'stock_reponer': {'p_todos': false},
  'stock_pedidos_a_entregar': {},
  'stock_a_revisar': {},
};

/// En la PC: con conexión, una vez por día, baja sola lo necesario para trabajar sin internet
/// (lo mismo que "Preparar para trabajar sin señal" del teléfono, más la plata y el stock).
/// Con `forzar` lo hace aunque ya esté hecho hoy (botón "Actualizar ahora").
Future<void> prepararEquipoSiHaceFalta(
  SupabaseClient c, {
  bool administrador = false,
  bool forzar = false,
}) async {
  final uid = c.auth.currentUser?.id;
  if (uid == null || preparandoEquipo.value) return;
  try {
    final ultima = await leerPreparacion(uid);
    if (ultima != null) preparacionEquipo.value = ultima.fecha;
    if (sesionSinConexion.value) return;
    if (!forzar && ultima != null && DateTime.now().difference(ultima.fecha).inHours < 20) return;
    preparandoEquipo.value = true;
    if (administrador) {
      for (final consulta in _consultasAdministrador.entries) {
        try {
          await withoutCacheFallback(() => c.rpc(consulta.key, params: consulta.value, get: true));
        } catch (_) {}
      }
    }
    final hecha = await prepararSinConexion(c, simultaneas: 4);
    preparacionEquipo.value = hecha.fecha;
  } catch (_) {
    // Sin conexión o a medias: lo que se guardó sirve igual; se reintenta en la próxima vuelta.
  } finally {
    preparandoEquipo.value = false;
  }
}

Timer? _preparacionDiaria;

/// En la PC la app queda abierta (en la bandeja) días enteros: se revisa cada hora si toca preparar.
void prepararEquipoCadaDia(SupabaseClient c, {required bool administrador}) {
  if (_preparacionDiaria != null) return;
  // Un rato después de abrir, para no demorar el inicio.
  Timer(const Duration(seconds: 15), () => prepararEquipoSiHaceFalta(c, administrador: administrador));
  _preparacionDiaria = Timer.periodic(
    const Duration(hours: 1),
    (_) => prepararEquipoSiHaceFalta(c, administrador: administrador),
  );
}

// ---------------------------------------------------------------------------------------------------------------
// Usuario dado de baja (1.23.0). Con internet: al abrir, al volver a la app y cada 5 minutos se pregunta al
// servidor; si el usuario fue dado de baja, la app borra lo guardado en el equipo y cierra la sesión.
// Sin internet el teléfono no puede enterarse: para un preventista, si pasan más de 3 días sin poder comprobarlo,
// la app se bloquea hasta que se conecte (lo guardado no se borra).

/// true: el usuario fue dado de baja (la pantalla de inicio borra todo y vuelve al ingreso).
final usuarioDadoDeBaja = ValueNotifier<bool>(false);

/// true: preventista sin poder comprobar su usuario hace más de [limiteSinVerificar].
final usuarioSinVerificar = ValueNotifier<bool>(false);
const limiteSinVerificar = Duration(days: 3);

String _claveVerificado(String uid) => appConfig.localPreferenceKey('usuario_verificado_$uid');

/// Login bloqueado (dado de baja): el servidor lo dice como "banned".
bool esUsuarioBloqueado(Object error) =>
    error is AuthException &&
    (error.code == 'user_banned' || error.message.toLowerCase().contains('banned'));

enum ResultadoVerificacion { activo, dadoDeBaja, sinVerificar, sinCambios }

/// La decisión, sin red ni equipo (para las pruebas).
@visibleForTesting
ResultadoVerificacion decidirVerificacion({
  bool? activo,
  bool errorDeRed = false,
  bool bloqueado = false,
  DateTime? ultimaVerificacion,
  required DateTime ahora,
  required bool conLimite,
}) {
  if (bloqueado || activo == false) return ResultadoVerificacion.dadoDeBaja;
  if (activo == true) return ResultadoVerificacion.activo;
  if (!errorDeRed || !conLimite || ultimaVerificacion == null) return ResultadoVerificacion.sinCambios;
  return ahora.difference(ultimaVerificacion) > limiteSinVerificar
      ? ResultadoVerificacion.sinVerificar
      : ResultadoVerificacion.sinCambios;
}

/// Pregunta al servidor si el usuario sigue activo. [conLimite]: preventista (límite de 3 días sin comprobar).
Future<ResultadoVerificacion> verificarUsuario(SupabaseClient c, {required bool conLimite}) async {
  final uid = c.auth.currentUser?.id;
  if (uid == null) return ResultadoVerificacion.sinCambios;
  SharedPreferences? prefs;
  try {
    prefs = await SharedPreferences.getInstance();
  } catch (_) {}
  final guardada = DateTime.tryParse(prefs?.getString(_claveVerificado(uid)) ?? '');
  if (guardada == null) {
    // Primera vez con esta versión: cuenta desde ahora (no bloquea a nadie que se actualizó sin señal).
    await prefs?.setString(_claveVerificado(uid), DateTime.now().toIso8601String());
  }
  bool? activo;
  var red = false;
  var bloqueado = false;
  try {
    final Object? r = await c.rpc('mi_usuario_activo').timeout(const Duration(seconds: 15));
    if (r is bool) activo = r;
  } catch (error) {
    bloqueado = esUsuarioBloqueado(error);
    red = esErrorDeRed(error) || isUncertainRequestError(error);
  }
  final resultado = decidirVerificacion(
    activo: activo,
    errorDeRed: red,
    bloqueado: bloqueado,
    ultimaVerificacion: guardada ?? DateTime.now(),
    ahora: DateTime.now(),
    conLimite: conLimite,
  );
  switch (resultado) {
    case ResultadoVerificacion.activo:
      await prefs?.setString(_claveVerificado(uid), DateTime.now().toIso8601String());
      usuarioSinVerificar.value = false;
    case ResultadoVerificacion.dadoDeBaja:
      usuarioDadoDeBaja.value = true;
    case ResultadoVerificacion.sinVerificar:
      usuarioSinVerificar.value = true;
    case ResultadoVerificacion.sinCambios:
      break;
  }
  return resultado;
}

Timer? _vigilanciaUsuario;
AppLifecycleListener? _alVolver;

/// Se llama una vez cargado el perfil: comprueba ahora, al volver a la app y cada 5 minutos.
void vigilarUsuario(SupabaseClient c, {required bool conLimite}) {
  unawaited(verificarUsuario(c, conLimite: conLimite));
  _vigilanciaUsuario ??= Timer.periodic(
    const Duration(minutes: 5),
    (_) => verificarUsuario(c, conLimite: conLimite),
  );
  _alVolver ??= AppLifecycleListener(onResume: () => verificarUsuario(c, conLimite: conLimite));
}

void dejarDeVigilarUsuario() {
  _vigilanciaUsuario?.cancel();
  _vigilanciaUsuario = null;
  _alVolver?.dispose();
  _alVolver = null;
}
