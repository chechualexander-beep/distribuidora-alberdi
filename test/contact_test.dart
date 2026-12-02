import 'package:distribuidora_alberdi/core/app_config.dart';
import 'package:distribuidora_alberdi/features/contacts/campaigns_page.dart';
import 'package:distribuidora_alberdi/features/contacts/contact_data.dart';
import 'package:distribuidora_alberdi/features/contacts/contact_guide_page.dart';
import 'package:distribuidora_alberdi/features/contacts/contact_today_page.dart';
import 'package:distribuidora_alberdi/features/contacts/group_send_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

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
    final api = FakeContactApi(
      ContactDay.fromJson({
        'hoy': lunes,
        'manana': '2026-12-01',
        'visitar': [cliente('c1', 'Almacén Don Pedro', dia: 1, zona: 'Leales', duenio: 'Juan Pérez')],
        'avisar': [cliente('c3', 'Super Ranchillos', dia: 2, zona: 'Ranchillos', modo: 'venta_directa', tel: null)],
        'sin_dia': 2,
      }),
    );
    final abiertos = <Uri>[];
    await tester.pumpWidget(MaterialApp(
      home: ContactTodayPage(isAdmin: true, api: api, launch: (uri) async {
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
    expect(api.llamadas, ['enlace c1', 'enviado c1']);
    expect(find.text(' Enviado'), findsOneWidget);
    expect(find.text('Faltan 1'), findsOneWidget);
  });

  test('campañas: estado, por cliente y ayudas', () {
    final camp = Campaign.fromJson({
      'id': 'k1', 'nombre': 'Recuperar jueves', 'estado': 'activa', 'token': 'a' * 64,
      'total': 3, 'enviados': 1, 'abrieron': 1, 'pidieron': 0, 'vence_at': '2026-12-03T20:00:00Z',
    });
    expect(camp.active, isTrue);
    expect(camp.sent, 1);
    final cc = CampaignClient.fromJson({
      ...cliente('c1', 'Kiosco', dia: 4),
      'ref': '0123456789ab', 'aperturas': 2, 'pidio': true, 'otras': ['Gaseosas'],
    });
    expect(cc.opens, 2);
    expect(cc.ordered, isTrue);
    expect(cc.others, ['Gaseosas']);
    expect(cc.markSent().sent, isTrue);
    expect(campaignLink('https://x.test#general=t', 'ref'), 'https://x.test#general=t&c=ref');
    final directa = ContactClient.fromJson(cliente('d', 'D', modo: 'venta_directa'));
    final mixta = ContactClient.fromJson(cliente('m', 'M', modo: 'mixta'));
    final pre = ContactClient.fromJson(cliente('p', 'P'));
    expect([directa, mixta, pre].where((c) => matchesMode(c, ModeFilter.direct)).map((c) => c.id), ['d', 'm']);
    expect([directa, mixta, pre].where((c) => matchesMode(c, ModeFilter.presale)).map((c) => c.id), ['m', 'p']);
    // cliente() trae último pedido el 23/11.
    expect(notOrderedSince(pre, 30, now: DateTime(2026, 12, 1)), isFalse);
    expect(notOrderedSince(pre, 7, now: DateTime(2026, 12, 1)), isTrue);
    expect(notOrderedSince(ContactClient.fromJson({'id': 'n', 'nombre_comercio': 'N'}), 30), isTrue);
  });

  testWidgets('campaña: Enviar manda el enlace con la marca del cliente y lo deja enviado', (tester) async {
    final api = FakeContactApi(ContactDay.fromJson({'hoy': lunes}));
    api.detalle = CampaignDetail.fromJson({
      'id': 'k1', 'nombre': 'Recuperar jueves', 'estado': 'activa', 'token': 'a' * 64, 'catalogo': 'Promo jueves',
      'mensaje': 'Hola {nombre}! El jueves pasamos: {enlace}',
      'clientes': [
        {...cliente('c1', 'Kiosco La Esquina', dia: 4, duenio: 'Ana'), 'ref': '0123456789ab'},
        {...cliente('c2', 'Bar El Tano', dia: 4, tel: null), 'ref': 'ba9876543210'},
      ],
    });
    final abiertos = <Uri>[];
    await tester.pumpWidget(MaterialApp(
      home: CampaignDetailPage(campaignId: 'k1', isAdmin: false, api: api, launch: (uri) async {
        abiertos.add(uri);
        return true;
      }),
    ));
    await tester.pumpAndSettle();
    expect(find.text('0/2'), findsOneWidget);
    expect(find.text('sin celular'), findsOneWidget);
    await tester.tap(find.byKey(const Key('campania-siguiente')));
    await tester.pumpAndSettle();
    final texto = abiertos.single.queryParameters['text']!;
    expect(texto, startsWith('Hola Ana! El jueves pasamos: '));
    expect(texto, endsWith('#general=${'a' * 64}&c=0123456789ab'));
    expect(api.llamadas, ['campaña k1 c1']);
    expect(find.text('1/2'), findsOneWidget);
    expect(find.textContaining('enviado, no lo abrió'), findsOneWidget);
    expect(find.byKey(const Key('campania-siguiente')), findsNothing); // el otro no tiene celular
  });

  testWidgets('el instructivo abre en el tema pedido', (tester) async {
    await tester.binding.setSurfaceSize(const Size(800, 1600));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(const MaterialApp(home: ContactGuidePage(open: ContactGuide.campaignSend)));
    await tester.pumpAndSettle();
    expect(find.text('Campañas: enviar y seguir'), findsOneWidget);
    expect(find.textContaining('a los que lo abrieron y no pidieron'), findsOneWidget);
    expect(find.textContaining('Tocá Enviar: se abre WhatsApp'), findsNothing); // los otros temas, cerrados
  });

  test('administrador: mis clientes o los de los preventistas', () {
    final mio = ContactClient.fromJson({...cliente('a', 'Mío', dia: 2), 'preventista_id': 'admin'});
    final ajeno = ContactClient.fromJson(cliente('b', 'De Martín', dia: 2)); // preventista u1
    expect(matchesOwner(mio, OwnerFilter.mine, 'admin'), isTrue);
    expect(matchesOwner(ajeno, OwnerFilter.mine, 'admin'), isFalse);
    expect(matchesOwner(ajeno, OwnerFilter.sellers, 'admin'), isTrue);
    expect(clientsOfGroup([mio, ajeno], by: GroupBy.day, days: {2}, owner: OwnerFilter.mine, me: 'admin').map((c) => c.id),
        ['a']);
  });
}

class FakeContactApi extends ContactApi {
  FakeContactApi(this.dia);
  final ContactDay dia;
  final llamadas = <String>[];

  @override
  Future<ContactDay> day() async => dia;
  @override
  Future<List<MessageTemplate>> templates() async => const [
    MessageTemplate(
      id: 'm1',
      name: 'Aviso de visita',
      text: 'Hola {nombre}! {cuando} pasamos por {zona}. Te dejo el catálogo: {enlace}',
      fromApp: true,
    ),
  ];
  @override
  Future<List<SendableCatalog>> catalogs() async => const [];
  @override
  Future<String> clientToken(String clientId) async {
    llamadas.add('enlace $clientId');
    return 'tok123';
  }

  @override
  Future<void> mark(String clientId, String state, {bool remove = false, String? detail}) async =>
      llamadas.add('$state $clientId');

  CampaignDetail? detalle;
  @override
  Future<CampaignDetail> campaign(String id) async => detalle!;
  @override
  Future<void> campaignSent(String campaignId, String clientId) async => llamadas.add('campaña $campaignId $clientId');
}
