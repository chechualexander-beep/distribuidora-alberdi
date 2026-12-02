import 'package:supabase_flutter/supabase_flutter.dart';

/// Un usuario de la app (lista del administrador).
class AppUser {
  const AppUser({
    required this.id,
    required this.name,
    this.lastName,
    this.email = '',
    this.role = 'preventista',
    this.active = true,
    this.catalog = false,
    this.deposit = false,
    this.photos = false,
    this.clients = 0,
    this.lastOrder,
    this.me = false,
  });
  final String id;
  final String name;
  final String? lastName;
  final String email;
  final String role;
  final bool active;
  final bool catalog, deposit, photos;
  final int clients;
  final DateTime? lastOrder;
  final bool me;

  bool get admin => role == 'administrador';
  String get fullName => [name, if ((lastName ?? '').isNotEmpty) lastName!].join(' ');

  /// Para elegir a quién asignar clientes: "Cristian (administrador)".
  String get label => admin ? '$fullName (administrador)' : fullName;

  factory AppUser.fromJson(Map<String, dynamic> j) => AppUser(
    id: j['id'].toString(),
    name: (j['nombre'] ?? '').toString(),
    lastName: j['apellido']?.toString(),
    email: (j['email'] ?? '').toString(),
    role: (j['rol'] ?? 'preventista').toString(),
    active: j['activo'] == true,
    catalog: j['puede_catalogo_general'] == true,
    deposit: j['puede_deposito'] == true,
    photos: j['puede_cargar_fotos'] == true,
    clients: (j['clientes'] as num?)?.toInt() ?? 0,
    lastOrder: DateTime.tryParse(j['ultimo_pedido']?.toString() ?? '')?.toLocal(),
    me: j['yo'] == true,
  );
}

/// Lo que piden las pantallas de usuarios y de asignar clientes (en las pruebas se reemplaza).
class UsersApi {
  const UsersApi([this.client]);
  final SupabaseClient? client;
  SupabaseClient get c => client ?? Supabase.instance.client;

  Future<List<AppUser>> list() async {
    final Object? r = await c.rpc('usuarios_listar');
    return [for (final e in (r as List)) AppUser.fromJson(Map<String, dynamic>.from(e as Map))];
  }

  Future<int> assign(List<String> clientIds, String userId) async {
    final Object? r = await c.rpc('clientes_asignar', params: {'p_clientes': clientIds, 'p_usuario': userId});
    return (r as num?)?.toInt() ?? 0;
  }

  Future<void> edit(AppUser u, {required String name, String? lastName, required bool catalog, required bool deposit, required bool photos}) =>
      c.rpc('usuario_editar', params: {
        'p_id': u.id,
        'p_nombre': name,
        'p_apellido': lastName,
        'p_catalogo': catalog,
        'p_deposito': deposit,
        'p_fotos': photos,
      });

  /// Alta, baja, reactivar y contraseña: la función del servidor (con la contraseña del administrador).
  Future<Map<String, dynamic>> manage(Map<String, dynamic> body) async {
    try {
      final r = await c.functions.invoke('gestionar-usuarios', body: body);
      final data = r.data is Map ? Map<String, dynamic>.from(r.data as Map) : <String, dynamic>{};
      if (data['error'] != null) throw UsersError(data['error'].toString());
      return data;
    } on FunctionException catch (e) {
      final d = e.details;
      final message = d is Map && d['error'] != null ? d['error'].toString() : 'No se pudo (${e.status}).';
      throw UsersError(message);
    }
  }
}

class UsersError implements Exception {
  const UsersError(this.message);
  final String message;
  @override
  String toString() => message;
}
