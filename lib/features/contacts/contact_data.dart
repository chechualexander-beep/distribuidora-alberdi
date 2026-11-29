import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/app_config.dart';
import '../../core/whatsapp_link.dart';
import '../clients/client_filters.dart';

// Contactar clientes: la lista del día, las marcas (enviado, respondió, visitado), los mensajes guardados y
// los enlaces de catálogo para mandar. WhatsApp no deja mandar en tanda desde un teléfono común: la app abre
// cada chat con el mensaje escrito y la persona toca Enviar.

/// Un cliente para contactar.
class ContactClient {
  const ContactClient({
    required this.id,
    required this.name,
    this.owner,
    this.phone,
    this.zone,
    this.locality,
    this.visitDay,
    this.saleMode = 'preventa',
    this.sellerId,
    this.seller,
    this.lastOrder,
    this.done = const {},
    this.hasCatalog = false,
  });

  final String id;
  final String name;
  final String? owner;

  /// Celular en formato de WhatsApp (549…), o null si no tiene o no es válido.
  final String? phone;
  final String? zone;
  final String? locality;
  final int? visitDay;
  final String saleMode;
  final String? sellerId;
  final String? seller;
  final DateTime? lastOrder;

  /// Lo hecho hoy: enviado, respondio, visitado.
  final Set<String> done;
  final bool hasCatalog;

  bool get sent => done.contains('enviado');
  bool get handled => done.isNotEmpty;

  /// Zona para mostrar y para el mensaje.
  String get place {
    final z = zone?.trim() ?? '';
    if (z.isNotEmpty) return z;
    final l = locality?.trim() ?? '';
    return l;
  }

  ContactClient copyWith({Set<String>? done}) => ContactClient(
    id: id,
    name: name,
    owner: owner,
    phone: phone,
    zone: zone,
    locality: locality,
    visitDay: visitDay,
    saleMode: saleMode,
    sellerId: sellerId,
    seller: seller,
    lastOrder: lastOrder,
    done: done ?? this.done,
    hasCatalog: hasCatalog,
  );

  /// De contactar_dia o de una fila de la tabla clientes.
  factory ContactClient.fromJson(Map<String, dynamic> json) => ContactClient(
    id: json['id'].toString(),
    name: (json['nombre_comercio'] ?? '').toString(),
    owner: json['propietario']?.toString(),
    phone: normalizeArgentineWhatsApp(json['telefono']?.toString()),
    zone: json['zona']?.toString(),
    locality: json['localidad']?.toString(),
    visitDay: diaVisitaCliente(json),
    saleMode: modoVentaCliente(json),
    sellerId: json['preventista_id']?.toString(),
    seller: (json['preventista']?.toString().trim().isEmpty ?? true) ? null : json['preventista'].toString().trim(),
    lastOrder: DateTime.tryParse(json['ultimo_pedido']?.toString() ?? '')?.toLocal(),
    done: {for (final e in (json['hecho'] as List? ?? const [])) e.toString()},
    hasCatalog: json['tiene_catalogo'] == true,
  );
}

/// La lista de un día.
class ContactDay {
  const ContactDay({
    required this.today,
    required this.nextVisit,
    this.visit = const [],
    this.notify = const [],
    this.withoutDay = 0,
  });

  final DateTime today;

  /// El próximo día de visita de los que se avisan (mañana; el sábado, el lunes).
  final DateTime nextVisit;

  /// Los que se visitan hoy.
  final List<ContactClient> visit;

  /// Venta directa (y mixta) que se visitan el próximo día: se les avisa hoy.
  final List<ContactClient> notify;
  final int withoutDay;

  List<ContactClient> get all => [...visit, ...notify];

  /// Sin ninguna marca todavía (lo que dice el inicio: "para contactar").
  int get pending => all.where((c) => !c.handled).length;

  factory ContactDay.fromJson(Map<String, dynamic> json) {
    List<ContactClient> list(Object? raw) => [
      for (final e in (raw as List? ?? const [])) ContactClient.fromJson(Map<String, dynamic>.from(e as Map)),
    ];
    final today = DateTime.tryParse(json['hoy']?.toString() ?? '') ?? DateTime.now();
    return ContactDay(
      today: today,
      nextVisit: DateTime.tryParse(json['manana']?.toString() ?? '') ?? today.add(const Duration(days: 1)),
      visit: list(json['visitar']),
      notify: list(json['avisar']),
      withoutDay: (json['sin_dia'] as num?)?.toInt() ?? 0,
    );
  }
}

Future<ContactDay> fetchContactDay(SupabaseClient c) async {
  final Object? r = await c.rpc('contactar_dia', params: const {}, get: true);
  return ContactDay.fromJson(Map<String, dynamic>.from(r as Map));
}

/// Marca (o quita) lo hecho hoy con un cliente. [detail]: por ejemplo, el nombre del mensaje.
Future<void> markContact(
  SupabaseClient c,
  String clientId,
  String state, {
  bool remove = false,
  String? detail,
}) => c.rpc(
  'contactar_marcar',
  params: {'p_cliente': clientId, 'p_estado': state, 'p_quitar': remove, 'p_detalle': detail},
);

/// Un mensaje guardado.
class MessageTemplate {
  const MessageTemplate({
    required this.id,
    required this.name,
    required this.text,
    this.shared = false,
    this.fromApp = false,
    this.mine = false,
    this.canDelete = false,
  });
  final String id;
  final String name;
  final String text;
  final bool shared;
  final bool fromApp;
  final bool mine;
  final bool canDelete;

  factory MessageTemplate.fromJson(Map<String, dynamic> json) => MessageTemplate(
    id: json['id'].toString(),
    name: (json['nombre'] ?? '').toString(),
    text: (json['texto'] ?? '').toString(),
    shared: json['compartida'] == true,
    fromApp: json['de_la_app'] == true,
    mine: json['mia'] == true,
    canDelete: json['puede_borrar'] == true,
  );
}

/// Por si el servidor todavía no los tiene (o no hay señal y nunca se leyeron).
const fallbackTemplates = [
  MessageTemplate(
    id: 'app-aviso',
    name: 'Aviso de visita',
    text:
        'Hola {nombre}! {cuando} pasamos por {zona}. Te dejo el catálogo con los precios de esta semana: {enlace}\n'
        'Si querés, armá tu pedido y te lo llevamos.',
    fromApp: true,
  ),
];

Future<List<MessageTemplate>> fetchTemplates(SupabaseClient c) async {
  try {
    final Object? r = await c.rpc('mensajes_listar', params: const {}, get: true);
    final list = [for (final e in (r as List)) MessageTemplate.fromJson(Map<String, dynamic>.from(e as Map))];
    return list.isEmpty ? fallbackTemplates : list;
  } catch (_) {
    return fallbackTemplates;
  }
}

Future<String> saveTemplate(SupabaseClient c, {String? id, required String name, required String text, bool shared = false}) async {
  final Object? r = await c.rpc(
    'mensaje_guardar',
    params: {'p_id': id, 'p_nombre': name, 'p_texto': text, 'p_compartida': shared},
  );
  return r.toString();
}

Future<void> deleteTemplate(SupabaseClient c, String id) => c.rpc('mensaje_borrar', params: {'p_id': id});

/// Un catálogo general vigente para mandar. [token] null: se creó antes de guardar los enlaces.
class SendableCatalog {
  const SendableCatalog({required this.id, required this.name, this.expiresAt, this.token});
  final String id;
  final String name;
  final DateTime? expiresAt;
  final String? token;
}

Future<List<SendableCatalog>> fetchSendableCatalogs(SupabaseClient c) async {
  final Object? r = await c.rpc('contactar_catalogos_generales', params: const {}, get: true);
  return [
    for (final raw in (r as List))
      () {
        final e = Map<String, dynamic>.from(raw as Map);
        return SendableCatalog(
          id: e['id'].toString(),
          name: (e['nombre'] ?? '').toString(),
          expiresAt: DateTime.tryParse(e['vence_at']?.toString() ?? '')?.toLocal(),
          token: e['token']?.toString(),
        );
      }(),
  ];
}

/// Token del catálogo propio del cliente (dura al menos 20 horas más; si no, se alarga o se hace uno de 36).
Future<String> clientCatalogToken(SupabaseClient c, String clientId) async {
  final Object? r = await c.rpc('contactar_enlace_cliente', params: {'p_cliente': clientId});
  return (r as Map)['token'].toString();
}

Uri _catalogSite() {
  const override = String.fromEnvironment('CATALOGO_URL');
  final base = Uri.parse(override.isNotEmpty ? override : appConfig.catalogUrl);
  return base.path == '/' ? base.replace(path: '') : base;
}

/// Enlace del catálogo propio de un cliente (igual que el de su ficha).
String clientCatalogLink(String token) => _catalogSite().replace(fragment: 'token=$token').toString();

/// Qué catálogo va en el mensaje.
enum CatalogChoice { own, general, none }

/// "Hoy", "Mañana", "El martes" (o "Esta semana" sin día de visita), según el día de visita del cliente.
String whenText(int? visitDay, DateTime today) {
  if (visitDay == null) return 'Esta semana';
  if (visitDay == today.weekday) return 'Hoy';
  if (visitDay == today.add(const Duration(days: 1)).weekday) return 'Mañana';
  return 'El ${nombreDiaVisita(visitDay).toLowerCase()}';
}

/// Primer nombre del dueño si está cargado; si no, el nombre del comercio.
String greetingName(ContactClient client) {
  final owner = client.owner?.trim() ?? '';
  if (owner.isNotEmpty) return owner.split(RegExp(r'\s+')).first;
  return client.name.trim();
}

/// Completa un mensaje: {nombre}, {comercio}, {zona}, {dia}, {cuando} y {enlace}. Sin enlace, se sacan las
/// oraciones que lo nombran (por ejemplo "Te dejo el catálogo: {enlace}").
String renderMessage(String template, ContactClient client, {required DateTime today, String? link}) {
  var text = template;
  if (link == null || link.isEmpty) {
    text = [
      for (final line in text.split('\n'))
        line
            .split(RegExp(r'(?<=[.!?])\s+'))
            .where((sentence) => !sentence.contains('{enlace}'))
            .join(' '),
    ].where((line) => line.trim().isNotEmpty).join('\n');
  }
  final place = client.place.isEmpty ? 'tu zona' : client.place;
  return text
      .replaceAll('{nombre}', greetingName(client))
      .replaceAll('{comercio}', client.name.trim())
      .replaceAll('{zona}', place)
      .replaceAll('{dia}', client.visitDay == null ? 'esta semana' : nombreDiaVisita(client.visitDay).toLowerCase())
      .replaceAll('{cuando}', whenText(client.visitDay, today))
      .replaceAll('{enlace}', link ?? '')
      .trim();
}

/// "hace 3 días", "hoy", "nunca".
String lastOrderText(DateTime? last, {DateTime? now}) {
  if (last == null) return 'sin pedidos';
  final n = now ?? DateTime.now();
  final days = DateTime(n.year, n.month, n.day).difference(DateTime(last.year, last.month, last.day)).inDays;
  if (days <= 0) return 'último pedido hoy';
  if (days == 1) return 'último pedido ayer';
  return 'último pedido hace $days días';
}

/// Todo lo que las pantallas de Contactar le piden al servidor (en las pruebas se reemplaza por uno falso).
class ContactApi {
  const ContactApi([this.client]);
  final SupabaseClient? client;
  SupabaseClient get c => client ?? Supabase.instance.client;

  String? get userId => c.auth.currentUser?.id;
  Future<ContactDay> day() => fetchContactDay(c);
  Future<List<MessageTemplate>> templates() => fetchTemplates(c);
  Future<List<SendableCatalog>> catalogs() async {
    try {
      return await fetchSendableCatalogs(c);
    } catch (_) {
      return const [];
    }
  }

  Future<String> clientToken(String clientId) => clientCatalogToken(c, clientId);
  Future<void> mark(String clientId, String state, {bool remove = false, String? detail}) =>
      markContact(c, clientId, state, remove: remove, detail: detail);
  Future<String> save({String? id, required String name, required String text, bool shared = false}) =>
      saveTemplate(c, id: id, name: name, text: text, shared: shared);
  Future<void> delete(String id) => deleteTemplate(c, id);
}
