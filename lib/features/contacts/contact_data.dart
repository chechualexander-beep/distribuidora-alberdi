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
    this.inCampaigns = const [],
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

  /// Campañas activas en las que ya está (solo en la lista para armar campañas).
  final List<String> inCampaigns;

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
    inCampaigns: inCampaigns,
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
    inCampaigns: [for (final o in (json['en_campanias'] as List? ?? const [])) o.toString()],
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

  String? get userId {
    try {
      return c.auth.currentUser?.id;
    } catch (_) {
      return null; // sin Supabase (pruebas)
    }
  }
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

  // Campañas
  Future<List<Campaign>> campaigns() async {
    final Object? r = await c.rpc('campanias_listar', params: const {}, get: true);
    return [for (final e in (r as List)) Campaign.fromJson(Map<String, dynamic>.from(e as Map))];
  }

  Future<CampaignDetail> campaign(String id) async {
    final Object? r = await c.rpc('campania_detalle', params: {'p_id': id}, get: true);
    if (r == null) throw StateError('La campaña ya no existe');
    return CampaignDetail.fromJson(Map<String, dynamic>.from(r as Map));
  }

  Future<List<ContactClient>> candidates() async {
    final Object? r = await c.rpc('campania_candidatos', params: const {}, get: true);
    return [for (final e in (r as List)) ContactClient.fromJson(Map<String, dynamic>.from(e as Map))];
  }

  Future<String> saveCampaign({
    String? id,
    required String name,
    String? catalogId,
    required String message,
    List<String> add = const [],
    List<String> remove = const [],
  }) async {
    final Object? r = await c.rpc('campania_guardar', params: {
      'p_id': id,
      'p_nombre': name,
      'p_catalogo': catalogId,
      'p_mensaje': message,
      'p_agregar': add,
      'p_quitar': remove,
    });
    return r.toString();
  }

  Future<void> campaignSent(String campaignId, String clientId) =>
      c.rpc('campania_enviado', params: {'p_id': campaignId, 'p_cliente': clientId});
  Future<void> finishCampaign(String id, {bool finish = true}) =>
      c.rpc('campania_terminar', params: {'p_id': id, 'p_terminar': finish});
  Future<void> deleteCampaign(String id) => c.rpc('campania_borrar', params: {'p_id': id});
}

/// Una campaña: un catálogo general + un mensaje + clientes elegidos.
class Campaign {
  const Campaign({
    required this.id,
    required this.name,
    this.message = '',
    this.creator,
    this.catalogId,
    this.catalogName,
    this.token,
    this.expiresAt,
    this.state = 'activa',
    this.total = 0,
    this.sent = 0,
    this.opened = 0,
    this.ordered = 0,
  });
  final String id;
  final String name;
  final String message;
  final String? creator;
  final String? catalogId;
  final String? catalogName;

  /// Token del catálogo general (null: el catálogo se creó antes de guardar los enlaces).
  final String? token;
  final DateTime? expiresAt;

  /// activa, vencida (el catálogo venció o se revocó) o terminada.
  final String state;
  final int total, sent, opened, ordered;

  bool get active => state == 'activa';

  factory Campaign.fromJson(Map<String, dynamic> j) {
    int n(String k) => (j[k] as num?)?.toInt() ?? 0;
    String? t(String k) => (j[k]?.toString().trim().isEmpty ?? true) ? null : j[k].toString();
    return Campaign(
      id: j['id'].toString(),
      name: (j['nombre'] ?? '').toString(),
      message: (j['mensaje'] ?? '').toString(),
      creator: t('creador'),
      catalogId: t('catalogo_id'),
      catalogName: t('catalogo'),
      token: t('token'),
      expiresAt: DateTime.tryParse(j['vence_at']?.toString() ?? '')?.toLocal(),
      state: (j['estado'] ?? 'activa').toString(),
      total: n('total'),
      sent: n('enviados'),
      opened: n('abrieron'),
      ordered: n('pidieron'),
    );
  }
}

/// Un cliente dentro de una campaña.
class CampaignClient {
  const CampaignClient({
    required this.client,
    required this.ref,
    this.sentAt,
    this.opens = 0,
    this.lastOpen,
    this.ordered = false,
    this.contactedToday = false,
    this.others = const [],
  });
  final ContactClient client;

  /// Marca del cliente en el enlace ("&c=…"): así se sabe quién lo abrió.
  final String ref;
  final DateTime? sentAt;
  final int opens;
  final DateTime? lastOpen;
  final bool ordered;
  final bool contactedToday;

  /// Otras campañas activas en las que está.
  final List<String> others;

  bool get sent => sentAt != null;

  CampaignClient markSent() => CampaignClient(
    client: client,
    ref: ref,
    sentAt: DateTime.now(),
    opens: opens,
    lastOpen: lastOpen,
    ordered: ordered,
    contactedToday: true,
    others: others,
  );

  factory CampaignClient.fromJson(Map<String, dynamic> j) => CampaignClient(
    client: ContactClient.fromJson(j),
    ref: (j['ref'] ?? '').toString(),
    sentAt: DateTime.tryParse(j['enviado_at']?.toString() ?? '')?.toLocal(),
    opens: (j['aperturas'] as num?)?.toInt() ?? 0,
    lastOpen: DateTime.tryParse(j['ultima_apertura']?.toString() ?? '')?.toLocal(),
    ordered: j['pidio'] == true,
    contactedToday: j['contactado_hoy'] == true,
    others: [for (final o in (j['otras'] as List? ?? const [])) o.toString()],
  );
}

class CampaignDetail {
  const CampaignDetail(this.campaign, this.clients);
  final Campaign campaign;
  final List<CampaignClient> clients;

  factory CampaignDetail.fromJson(Map<String, dynamic> j) => CampaignDetail(
    Campaign.fromJson(j),
    [for (final e in (j['clientes'] as List? ?? const [])) CampaignClient.fromJson(Map<String, dynamic>.from(e as Map))],
  );
}

/// Enlace del catálogo general de la campaña con la marca del cliente.
String campaignLink(String generalLink, String ref) => ref.isEmpty ? generalLink : '$generalLink&c=$ref';

/// Administrador: sus clientes propios, los de los preventistas, o todos.
enum OwnerFilter { all, mine, sellers }

bool matchesOwner(ContactClient c, OwnerFilter filter, String? me) => switch (filter) {
  OwnerFilter.all => true,
  OwnerFilter.mine => me != null && c.sellerId == me,
  OwnerFilter.sellers => c.sellerId != me,
};

/// Ayudas para armar la lista: cómo le vendemos.
enum ModeFilter { all, presale, direct }

bool matchesMode(ContactClient c, ModeFilter mode) => switch (mode) {
  ModeFilter.all => true,
  ModeFilter.presale => c.saleMode == 'preventa' || c.saleMode == 'mixta',
  ModeFilter.direct => c.saleMode == 'venta_directa' || c.saleMode == 'mixta',
};

/// Los que no compran hace [days] días o más (o nunca compraron).
bool notOrderedSince(ContactClient c, int days, {DateTime? now}) {
  final last = c.lastOrder;
  if (last == null) return true;
  return (now ?? DateTime.now()).difference(last).inDays >= days;
}
