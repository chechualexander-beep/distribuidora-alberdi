import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;

import '../../core/app_theme.dart';
import '../../core/network_status.dart' show describeSavedAt;
import 'users_data.dart';

/// Usuarios (solo el administrador y solo en la PC): alta, baja, reactivar, contraseña y permisos.
/// Cada alta, baja, reactivación o contraseña pide la contraseña del administrador.
class UsersPage extends StatefulWidget {
  const UsersPage({super.key, this.api = const UsersApi()});
  final UsersApi api;

  @override
  State<UsersPage> createState() => _UsersPageState();
}

class _UsersPageState extends State<UsersPage> {
  List<AppUser>? _users;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final list = await widget.api.list();
      if (mounted) {
        setState(() {
          _users = list;
          _error = null;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _error = e is PostgrestException ? e.message : 'No se pudo leer: $e');
    }
  }

  void _say(String text) {
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  /// Corre una operación con la función del servidor, mostrando el error tal cual llega.
  Future<Map<String, dynamic>?> _manage(Map<String, dynamic> body) async {
    try {
      return await widget.api.manage(body);
    } on UsersError catch (e) {
      _say(e.message);
    } catch (_) {
      _say('No se pudo: revisá la conexión.');
    }
    return null;
  }

  Future<void> _create() async {
    final f = await showDialog<_UserForm>(context: context, builder: (_) => const _UserDialog());
    if (f == null) return;
    final r = await _manage({
      'accion': 'crear',
      'confirmacion': f.myPassword,
      'nombre': f.name,
      'apellido': f.lastName,
      'email': f.email,
      'password': f.password,
      'rol': 'preventista',
      'catalogo': f.catalog,
      'deposito': f.deposit,
      'fotos': f.photos,
    });
    if (r == null) return;
    _say('Listo: ${f.name} ya puede entrar con ${f.email} y la contraseña que le pusiste.');
    await _load();
  }

  Future<void> _edit(AppUser u) async {
    final f = await showDialog<_UserForm>(context: context, builder: (_) => _UserDialog(editing: u));
    if (f == null) return;
    try {
      await widget.api.edit(u, name: f.name, lastName: f.lastName, catalog: f.catalog, deposit: f.deposit, photos: f.photos);
      await _load();
    } catch (e) {
      _say(e is PostgrestException ? e.message : 'No se pudo guardar.');
    }
  }

  Future<void> _password(AppUser u) async {
    final f = await showDialog<(String, String)>(context: context, builder: (_) => _PasswordDialog(user: u));
    if (f == null) return;
    final r = await _manage({'accion': 'contrasena', 'id': u.id, 'password': f.$1, 'confirmacion': f.$2});
    if (r != null) _say('Contraseña de ${u.fullName} cambiada.');
  }

  Future<void> _deactivate(AppUser u) async {
    final others = (_users ?? const <AppUser>[]).where((x) => x.active && x.id != u.id).toList();
    final f = await showDialog<(String?, String)>(
      context: context,
      builder: (_) => _DeactivateDialog(user: u, others: others),
    );
    if (f == null) return;
    final r = await _manage({'accion': 'baja', 'id': u.id, 'reasignar': f.$1, 'confirmacion': f.$2});
    if (r == null) return;
    _say(r['aviso']?.toString() ??
        '${u.fullName} quedó dado de baja${((r['movidos'] as num?) ?? 0) > 0 ? ' y sus ${r['movidos']} clientes pasaron' : ''}. '
            'Su teléfono se bloquea apenas tenga internet.');
    await _load();
  }

  Future<void> _reactivate(AppUser u) async {
    final pwd = await showDialog<String>(
      context: context,
      builder: (_) => _ConfirmDialog(
        title: 'Reactivar a ${u.fullName}',
        text: 'Va a poder entrar otra vez con su email y su contraseña. Sus clientes no vuelven solos: '
            'pasáselos con "Asignar clientes".',
      ),
    );
    if (pwd == null) return;
    final r = await _manage({'accion': 'reactivar', 'id': u.id, 'confirmacion': pwd});
    if (r != null) {
      _say('${u.fullName} está activo otra vez.');
      await _load();
    }
  }

  @override
  Widget build(BuildContext context) {
    final users = _users;
    return Scaffold(
      appBar: AppBar(title: const Text('Usuarios')),
      body: users == null
          ? Center(child: _error == null ? const CircularProgressIndicator() : Text(_error!))
          : ListView(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
              children: [
                Row(
                  children: [
                    FilledButton.icon(
                      key: const Key('alta-usuario'),
                      onPressed: _create,
                      icon: const Icon(Icons.person_add_alt_1),
                      label: const Text('Dar de alta un preventista'),
                    ),
                    const SizedBox(width: 12),
                    const Expanded(
                      child: Text(
                        'Cada alta, baja o cambio de contraseña pide tu contraseña. '
                        'Al dar de baja, su teléfono borra los datos y se cierra apenas tenga internet.',
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                for (final u in users) _tile(u),
              ],
            ),
    );
  }

  Widget _tile(AppUser u) {
    final t = Tonos.of(context);
    final permisos = [
      if (u.catalog) 'catálogos generales y campañas',
      if (u.deposit) 'ayuda en el depósito',
      if (u.photos) 'carga fotos',
    ];
    return Card(
      key: Key('usuario-${u.id}'),
      child: ListTile(
        title: Row(
          children: [
            Flexible(child: Text(u.fullName + (u.me ? ' (vos)' : ''), overflow: TextOverflow.ellipsis)),
            const SizedBox(width: 8),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
              decoration: BoxDecoration(
                color: (u.active ? t.etiquetaVerde : t.etiquetaRoja).$1,
                borderRadius: BorderRadius.circular(6),
              ),
              child: Text(
                u.active ? (u.admin ? 'administrador' : 'preventista') : 'dado de baja',
                style: TextStyle(fontSize: 12, color: (u.active ? t.etiquetaVerde : t.etiquetaRoja).$2),
              ),
            ),
          ],
        ),
        subtitle: Text([
          u.email,
          '${u.clients} clientes',
          if (u.lastOrder != null) 'último pedido ${describeSavedAt(u.lastOrder!)}',
          if (permisos.isNotEmpty) 'puede: ${permisos.join(', ')}',
        ].join(' · ')),
        trailing: Wrap(
          spacing: 4,
          children: [
            if (!u.admin || u.me) TextButton(onPressed: () => _edit(u), child: const Text('Editar')),
            TextButton(onPressed: () => _password(u), child: const Text('Contraseña')),
            if (!u.me)
              u.active
                  ? TextButton(
                      key: Key('baja-${u.id}'),
                      style: TextButton.styleFrom(foregroundColor: t.rojo),
                      onPressed: () => _deactivate(u),
                      child: const Text('Dar de baja'),
                    )
                  : TextButton(onPressed: () => _reactivate(u), child: const Text('Reactivar')),
          ],
        ),
      ),
    );
  }
}

class _UserForm {
  const _UserForm({
    required this.name,
    this.lastName = '',
    this.email = '',
    this.password = '',
    this.myPassword = '',
    this.catalog = false,
    this.deposit = false,
    this.photos = false,
  });
  final String name, lastName, email, password, myPassword;
  final bool catalog, deposit, photos;
}

/// Alta (con email, contraseña inicial y la tuya) o editar nombre y permisos.
class _UserDialog extends StatefulWidget {
  const _UserDialog({this.editing});
  final AppUser? editing;
  @override
  State<_UserDialog> createState() => _UserDialogState();
}

class _UserDialogState extends State<_UserDialog> {
  late final _name = TextEditingController(text: widget.editing?.name ?? '');
  late final _lastName = TextEditingController(text: widget.editing?.lastName ?? '');
  final _email = TextEditingController();
  final _password = TextEditingController();
  final _mine = TextEditingController();
  late bool _catalog = widget.editing?.catalog ?? false;
  late bool _deposit = widget.editing?.deposit ?? false;
  late bool _photos = widget.editing?.photos ?? false;
  String? _problem;

  bool get _new => widget.editing == null;

  void _ok() {
    final problem = _name.text.trim().isEmpty
        ? 'Poné el nombre.'
        : _new && !_email.text.contains('@')
        ? 'Poné un email válido (es el usuario para entrar).'
        : _new && _password.text.length < 8
        ? 'La contraseña inicial tiene que tener al menos 8 letras o números.'
        : _new && _mine.text.isEmpty
        ? 'Escribí tu contraseña para confirmar.'
        : null;
    if (problem != null) return setState(() => _problem = problem);
    Navigator.pop(
      context,
      _UserForm(
        name: _name.text.trim(),
        lastName: _lastName.text.trim(),
        email: _email.text.trim(),
        password: _password.text,
        myPassword: _mine.text,
        catalog: _catalog,
        deposit: _deposit,
        photos: _photos,
      ),
    );
  }

  @override
  void dispose() {
    for (final c in [_name, _lastName, _email, _password, _mine]) {
      c.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(_new ? 'Dar de alta un preventista' : 'Editar a ${widget.editing!.fullName}'),
    content: SizedBox(
      width: 420,
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(key: const Key('alta-nombre'), controller: _name, decoration: const InputDecoration(labelText: 'Nombre')),
            TextField(controller: _lastName, decoration: const InputDecoration(labelText: 'Apellido')),
            if (_new) ...[
              TextField(
                key: const Key('alta-email'),
                controller: _email,
                keyboardType: TextInputType.emailAddress,
                decoration: const InputDecoration(labelText: 'Email (con esto entra a la app)'),
              ),
              TextField(
                key: const Key('alta-clave'),
                controller: _password,
                decoration: const InputDecoration(
                  labelText: 'Contraseña inicial (pasásela; la puede cambiar después)',
                  helperText: 'Al menos 8 letras o números',
                ),
              ),
            ],
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              value: _catalog,
              onChanged: (v) => setState(() => _catalog = v),
              title: const Text('Catálogos generales y campañas'),
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              value: _deposit,
              onChanged: (v) => setState(() => _deposit = v),
              title: const Text('Ayuda en el depósito'),
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              value: _photos,
              onChanged: (v) => setState(() => _photos = v),
              title: const Text('Cargar fotos de productos'),
            ),
            if (_new)
              TextField(
                key: const Key('alta-mi-clave'),
                controller: _mine,
                obscureText: true,
                decoration: const InputDecoration(labelText: 'Tu contraseña (para confirmar)'),
              ),
            if (_problem != null)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(_problem!, style: TextStyle(color: Tonos.of(context).rojo)),
              ),
          ],
        ),
      ),
    ),
    actions: [
      TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancelar')),
      FilledButton(key: const Key('alta-guardar'), onPressed: _ok, child: Text(_new ? 'Dar de alta' : 'Guardar')),
    ],
  );
}

class _PasswordDialog extends StatefulWidget {
  const _PasswordDialog({required this.user});
  final AppUser user;
  @override
  State<_PasswordDialog> createState() => _PasswordDialogState();
}

class _PasswordDialogState extends State<_PasswordDialog> {
  final _new = TextEditingController();
  final _mine = TextEditingController();
  String? _problem;

  @override
  void dispose() {
    _new.dispose();
    _mine.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text('Contraseña de ${widget.user.fullName}'),
    content: SizedBox(
      width: 400,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextField(
            controller: _new,
            decoration: const InputDecoration(labelText: 'Contraseña nueva', helperText: 'Al menos 8 letras o números'),
          ),
          TextField(
            controller: _mine,
            obscureText: true,
            decoration: const InputDecoration(labelText: 'Tu contraseña (para confirmar)'),
          ),
          if (_problem != null)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(_problem!, style: TextStyle(color: Tonos.of(context).rojo)),
            ),
        ],
      ),
    ),
    actions: [
      TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancelar')),
      FilledButton(
        onPressed: () {
          if (_new.text.length < 8) return setState(() => _problem = 'Al menos 8 letras o números.');
          if (_mine.text.isEmpty) return setState(() => _problem = 'Escribí tu contraseña para confirmar.');
          Navigator.pop(context, (_new.text, _mine.text));
        },
        child: const Text('Cambiar'),
      ),
    ],
  );
}

class _DeactivateDialog extends StatefulWidget {
  const _DeactivateDialog({required this.user, required this.others});
  final AppUser user;
  final List<AppUser> others;
  @override
  State<_DeactivateDialog> createState() => _DeactivateDialogState();
}

class _DeactivateDialogState extends State<_DeactivateDialog> {
  final _mine = TextEditingController();
  late String? _to = widget.user.clients > 0 ? widget.others.where((u) => u.me).firstOrNull?.id : null;
  String? _problem;

  @override
  void dispose() {
    _mine.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text('Dar de baja a ${widget.user.fullName}'),
    content: SizedBox(
      width: 440,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'No va a poder entrar más. Su teléfono borra los datos guardados y se cierra apenas tenga internet '
            '(lo que no haya enviado se pierde). Sus pedidos y comisiones anteriores quedan como están.',
          ),
          if (widget.user.clients > 0) ...[
            const SizedBox(height: 12),
            Text('Sus ${widget.user.clients} clientes pasan a:'),
            DropdownButton<String?>(
              key: const Key('baja-reasignar'),
              isExpanded: true,
              value: _to,
              items: [
                for (final u in widget.others) DropdownMenuItem(value: u.id, child: Text(u.label)),
                const DropdownMenuItem(value: null, child: Text('Dejarlos como están (asignarlos después)')),
              ],
              onChanged: (v) => setState(() => _to = v),
            ),
          ],
          TextField(
            key: const Key('baja-mi-clave'),
            controller: _mine,
            obscureText: true,
            decoration: const InputDecoration(labelText: 'Tu contraseña (para confirmar)'),
          ),
          if (_problem != null)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(_problem!, style: TextStyle(color: Tonos.of(context).rojo)),
            ),
        ],
      ),
    ),
    actions: [
      TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancelar')),
      FilledButton(
        key: const Key('baja-confirmar'),
        style: FilledButton.styleFrom(backgroundColor: Tonos.of(context).rojo),
        onPressed: () {
          if (_mine.text.isEmpty) return setState(() => _problem = 'Escribí tu contraseña para confirmar.');
          Navigator.pop(context, (_to, _mine.text));
        },
        child: const Text('Dar de baja'),
      ),
    ],
  );
}

class _ConfirmDialog extends StatefulWidget {
  const _ConfirmDialog({required this.title, required this.text});
  final String title, text;
  @override
  State<_ConfirmDialog> createState() => _ConfirmDialogState();
}

class _ConfirmDialogState extends State<_ConfirmDialog> {
  final _mine = TextEditingController();

  @override
  void dispose() {
    _mine.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.title),
    content: SizedBox(
      width: 400,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(widget.text),
          TextField(
            controller: _mine,
            obscureText: true,
            decoration: const InputDecoration(labelText: 'Tu contraseña (para confirmar)'),
          ),
        ],
      ),
    ),
    actions: [
      TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancelar')),
      FilledButton(
        onPressed: () {
          if (_mine.text.isNotEmpty) Navigator.pop(context, _mine.text);
        },
        child: const Text('Confirmar'),
      ),
    ],
  );
}
