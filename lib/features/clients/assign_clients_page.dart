import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/offline_queries.dart';
import '../users/users_data.dart';
import 'client_filters.dart';

/// Administrador: pasar varios clientes de una vez a un preventista o a sí mismo (clientes propios).
class AssignClientsPage extends StatefulWidget {
  const AssignClientsPage({super.key, this.api = const UsersApi(), this.loadClients});
  final UsersApi api;

  /// Para las pruebas; por defecto, todos los clientes activos.
  final Future<List<Map<String, dynamic>>> Function()? loadClients;

  @override
  State<AssignClientsPage> createState() => _AssignClientsPageState();
}

class _AssignClientsPageState extends State<AssignClientsPage> {
  List<Map<String, dynamic>> _clients = const [];
  List<AppUser> _users = const [];
  final _selected = <String>{};
  final _search = TextEditingController();
  String _owner = ''; // '' todos, '-' sin asignar, o el id del usuario
  String? _target;
  bool _loading = true;
  bool _saving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      Future<List<Map<String, dynamic>>> clientes() {
        final load = widget.loadClients;
        if (load != null) return load();
        final c = Supabase.instance.client;
        return consultarClientesActivos(c, uid: c.auth.currentUser?.id ?? '', administrador: true);
      }

      final results = await Future.wait<Object>([clientes(), widget.api.list()]);
      if (!mounted) return;
      setState(() {
        _clients = results[0] as List<Map<String, dynamic>>;
        _users = (results[1] as List<AppUser>).where((u) => u.active).toList();
        _target ??= _users.where((u) => u.me).firstOrNull?.id;
        _loading = false;
      });
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = e is PostgrestException ? e.message : 'No se pudo leer: $e';
          _loading = false;
        });
      }
    }
  }

  String _ownerName(Object? id) =>
      _users.where((u) => u.id == id?.toString()).firstOrNull?.label ?? (id == null ? 'Sin asignar' : 'Otro usuario');

  List<Map<String, dynamic>> get _visible {
    final q = normalizarCliente(_search.text);
    return [
      for (final c in _clients)
        if ((_owner.isEmpty ||
                (_owner == '-' ? c['preventista_id'] == null : c['preventista_id']?.toString() == _owner)) &&
            (q.isEmpty ||
                normalizarCliente('${c['nombre_comercio']} ${c['propietario'] ?? ''} ${c['zona'] ?? ''} ${c['localidad'] ?? ''}')
                    .contains(q)))
          c,
    ];
  }

  Future<void> _assign() async {
    final target = _target;
    if (target == null || _selected.isEmpty) return;
    setState(() => _saving = true);
    try {
      final n = await widget.api.assign(_selected.toList(), target);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Listo: $n ${n == 1 ? 'cliente pasó' : 'clientes pasaron'} a ${_ownerName(target)}.')),
      );
      setState(() {
        _clients = [
          for (final c in _clients) _selected.contains(c['id'].toString()) ? {...c, 'preventista_id': target} : c,
        ];
        _selected.clear();
      });
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(e is PostgrestException ? e.message : 'No se pudo (¿sin señal?).')),
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return Scaffold(appBar: AppBar(title: const Text('Asignar clientes')), body: const Center(child: CircularProgressIndicator()));
    }
    if (_error != null) {
      return Scaffold(appBar: AppBar(title: const Text('Asignar clientes')), body: Center(child: Text(_error!)));
    }
    final visible = _visible;
    final allVisibleSelected = visible.isNotEmpty && visible.every((c) => _selected.contains(c['id'].toString()));
    return Scaffold(
      appBar: AppBar(title: const Text('Asignar clientes')),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 12, 12, 4),
            child: Row(
              children: [
                Expanded(
                  child: TextField(
                    key: const Key('buscar-asignar'),
                    controller: _search,
                    onChanged: (_) => setState(() {}),
                    decoration: const InputDecoration(
                      prefixIcon: Icon(Icons.search),
                      hintText: 'Nombre, dueño, zona o localidad',
                      border: OutlineInputBorder(),
                      isDense: true,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                DropdownButton<String>(
                  key: const Key('filtro-asignado'),
                  value: _owner,
                  items: [
                    const DropdownMenuItem(value: '', child: Text('De todos')),
                    for (final u in _users) DropdownMenuItem(value: u.id, child: Text('De ${u.label}')),
                    const DropdownMenuItem(value: '-', child: Text('Sin asignar')),
                  ],
                  onChanged: (v) => setState(() => _owner = v ?? ''),
                ),
              ],
            ),
          ),
          CheckboxListTile(
            key: const Key('elegir-todos'),
            dense: true,
            value: allVisibleSelected,
            onChanged: (v) => setState(() {
              for (final c in visible) {
                v == true ? _selected.add(c['id'].toString()) : _selected.remove(c['id'].toString());
              }
            }),
            title: Text('Elegir los ${visible.length} que se ven'),
          ),
          const Divider(height: 1),
          Expanded(
            child: ListView.builder(
              itemCount: visible.length,
              itemBuilder: (context, i) {
                final c = visible[i];
                return CheckboxListTile(
                    key: Key('asignar-${c['id']}'),
                    dense: true,
                    value: _selected.contains(c['id'].toString()),
                    onChanged: (v) => setState(
                      () => v == true ? _selected.add(c['id'].toString()) : _selected.remove(c['id'].toString()),
                    ),
                    title: Text(c['nombre_comercio']?.toString() ?? ''),
                    subtitle: Text([
                      if ((c['zona'] ?? c['localidad']) != null) (c['zona'] ?? c['localidad']).toString(),
                      if (diaVisitaCliente(c) != null) nombreDiaVisita(diaVisitaCliente(c)),
                      _ownerName(c['preventista_id']),
                    ].join(' · ')),
                  );
              },
            ),
          ),
        ],
      ),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Row(
            children: [
              const Text('Pasar a '),
              Expanded(
                child: DropdownButton<String>(
                  key: const Key('asignar-a'),
                  isExpanded: true,
                  value: _target,
                  items: [for (final u in _users) DropdownMenuItem(value: u.id, child: Text(u.label))],
                  onChanged: (v) => setState(() => _target = v),
                ),
              ),
              const SizedBox(width: 8),
              FilledButton(
                key: const Key('asignar-boton'),
                onPressed: _saving || _selected.isEmpty || _target == null ? null : _assign,
                child: Text('Asignar ${_selected.length}'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
