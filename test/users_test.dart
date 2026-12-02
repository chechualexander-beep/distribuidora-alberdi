import 'package:distribuidora_alberdi/features/clients/assign_clients_page.dart';
import 'package:distribuidora_alberdi/features/users/users_data.dart';
import 'package:distribuidora_alberdi/features/users/users_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class FakeUsersApi extends UsersApi {
  final pedidos = <Map<String, dynamic>>[];
  final asignados = <(List<String>, String)>[];
  List<AppUser> usuarios = const [
    AppUser(id: 'yo', name: 'Cristian', role: 'administrador', me: true, clients: 20),
    AppUser(id: 'm', name: 'Martín', lastName: 'Gómez', email: 'martin@x.test', clients: 3, catalog: true),
  ];

  @override
  Future<List<AppUser>> list() async => usuarios;
  @override
  Future<int> assign(List<String> clientIds, String userId) async {
    asignados.add((clientIds, userId));
    return clientIds.length;
  }

  @override
  Future<Map<String, dynamic>> manage(Map<String, dynamic> body) async {
    pedidos.add(body);
    return {'ok': true, 'movidos': 3};
  }
}

void main() {
  testWidgets('Usuarios: dar de baja pasa sus clientes y pide la contraseña', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1200, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final api = FakeUsersApi();
    await tester.pumpWidget(MaterialApp(home: UsersPage(api: api)));
    await tester.pumpAndSettle();
    expect(find.text('Cristian (vos)'), findsOneWidget);
    expect(find.byKey(const Key('baja-yo')), findsNothing); // a uno mismo no
    await tester.tap(find.byKey(const Key('baja-m')));
    await tester.pumpAndSettle();
    expect(find.text('Sus 3 clientes pasan a:'), findsOneWidget);
    await tester.tap(find.byKey(const Key('baja-confirmar')));
    await tester.pumpAndSettle();
    expect(find.text('Escribí tu contraseña para confirmar.'), findsOneWidget);
    expect(api.pedidos, isEmpty);
    await tester.enterText(find.byKey(const Key('baja-mi-clave')), 'secreta');
    await tester.tap(find.byKey(const Key('baja-confirmar')));
    await tester.pumpAndSettle();
    expect(api.pedidos.single, {'accion': 'baja', 'id': 'm', 'reasignar': 'yo', 'confirmacion': 'secreta'});
  });

  testWidgets('Usuarios: alta de un preventista', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1200, 1000));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final api = FakeUsersApi();
    await tester.pumpWidget(MaterialApp(home: UsersPage(api: api)));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('alta-usuario')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('alta-nombre')), 'Lucía');
    await tester.enterText(find.byKey(const Key('alta-email')), 'lucia@x.test');
    await tester.enterText(find.byKey(const Key('alta-clave')), 'corta');
    await tester.enterText(find.byKey(const Key('alta-mi-clave')), 'secreta');
    await tester.tap(find.byKey(const Key('alta-guardar')));
    await tester.pumpAndSettle();
    expect(find.textContaining('al menos 8'), findsWidgets);
    await tester.enterText(find.byKey(const Key('alta-clave')), 'larga1234');
    await tester.tap(find.byKey(const Key('alta-guardar')));
    await tester.pumpAndSettle();
    expect(api.pedidos.single['accion'], 'crear');
    expect(api.pedidos.single['email'], 'lucia@x.test');
    expect(api.pedidos.single['rol'], 'preventista');
  });

  testWidgets('Asignar clientes: elegir y pasar al administrador', (tester) async {
    await tester.binding.setSurfaceSize(const Size(900, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final api = FakeUsersApi();
    await tester.pumpWidget(MaterialApp(
      home: AssignClientsPage(
        api: api,
        loadClients: () async => [
          {'id': 'c1', 'nombre_comercio': 'Kiosco Uno', 'zona': 'Leales', 'preventista_id': 'm'},
          {'id': 'c2', 'nombre_comercio': 'Almacén Dos', 'zona': 'Leales', 'preventista_id': 'm'},
          {'id': 'c3', 'nombre_comercio': 'Bar Tres', 'zona': 'Centro', 'preventista_id': 'yo'},
        ],
      ),
    ));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('buscar-asignar')), 'leales');
    await tester.pumpAndSettle();
    expect(find.text('Bar Tres'), findsNothing);
    await tester.tap(find.byKey(const Key('elegir-todos')));
    await tester.pumpAndSettle();
    expect(find.text('Asignar 2'), findsOneWidget);
    await tester.tap(find.byKey(const Key('asignar-boton')));
    await tester.pumpAndSettle();
    expect(api.asignados.single.$2, 'yo'); // por defecto, a uno mismo
    expect(api.asignados.single.$1.toSet(), {'c1', 'c2'});
  });
}
