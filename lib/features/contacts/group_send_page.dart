import 'package:flutter/material.dart';

import '../../core/network_status.dart' show isUncertainRequestError;
import '../../core/offline_queries.dart';
import '../../core/whatsapp_link.dart';
import '../clients/client_filters.dart';
import 'contact_data.dart';
import 'contact_guide_page.dart';
import 'contact_send.dart';

enum GroupBy { zone, day }

/// Los clientes de un grupo: los de las zonas elegidas o los de los días de visita elegidos.
List<ContactClient> clientsOfGroup(
  List<ContactClient> clients, {
  required GroupBy by,
  Set<String> zones = const {},
  Set<int> days = const {},
  bool onlyDirect = false,
  OwnerFilter owner = OwnerFilter.all,
  String? me,
}) {
  String norm(String? v) => normalizarCliente(v);
  final wantedZones = {for (final z in zones) norm(z)};
  return [
    for (final c in clients)
      if ((by == GroupBy.zone ? wantedZones.contains(norm(c.place)) : days.contains(c.visitDay)) &&
          (!onlyDirect || seAvisaAntes(c.saleMode)) &&
          matchesOwner(c, owner, me))
        c,
  ]..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
}

/// "Enviar a un grupo": por zona o por día de visita, con un catálogo general o el propio de cada uno.
class GroupSendPage extends StatefulWidget {
  const GroupSendPage({super.key, required this.isAdmin, this.api = const ContactApi(), this.launch = launchWhatsAppLink});
  final bool isAdmin;
  final ContactApi api;
  final WhatsAppLauncher launch;

  @override
  State<GroupSendPage> createState() => _GroupSendPageState();
}

class _GroupSendPageState extends State<GroupSendPage> {
  ContactApi get _api => widget.api;
  List<ContactClient> _clients = const [];
  List<MessageTemplate> _templates = const [];
  List<SendableCatalog> _catalogs = const [];
  SendSetup _setup = const SendSetup();
  GroupBy _by = GroupBy.day;
  final _zones = <String>{};
  final _days = <int>{};
  bool _onlyDirect = false;
  OwnerFilter _owner = OwnerFilter.all;
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final uid = _api.userId ?? '';
      final results = await Future.wait<Object>([
        consultarClientesActivos(_api.c, uid: uid, administrador: widget.isAdmin),
        _api.templates(),
        _api.catalogs(),
      ]);
      if (!mounted) return;
      setState(() {
        _clients = [for (final row in results[0] as List<Fila>) ContactClient.fromJson(row)];
        _templates = results[1] as List<MessageTemplate>;
        _catalogs = results[2] as List<SendableCatalog>;
        if (_setup.templateId == null && _setup.text.isEmpty) _setup = initialSetup(_templates);
        if (_days.isEmpty) _days.add(DateTime.now().add(const Duration(days: 1)).weekday);
      });
    } catch (error) {
      if (mounted) {
        setState(() => _error = isUncertainRequestError(error)
            ? 'Sin conexión y sin una copia guardada. Probá de nuevo cuando haya señal.'
            : 'No se pudieron leer los clientes: $error');
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _reloadTemplates(String? selectId) async {
    final list = await _api.templates();
    if (!mounted) return;
    setState(() {
      _templates = list;
      final chosen = list.where((t) => t.id == selectId).firstOrNull;
      if (chosen != null) _setup = _setup.copyWith(templateId: chosen.id, templateName: chosen.name, text: chosen.text);
    });
  }

  List<ContactClient> get _group =>
      clientsOfGroup(
        _clients,
        by: _by,
        zones: _zones,
        days: _days,
        onlyDirect: _onlyDirect,
        owner: _owner,
        me: _api.userId,
      );

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Enviar a un grupo'),
        actions: const [ContactHelpButton(topic: ContactGuide.group)],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(_error!, textAlign: TextAlign.center),
                    const SizedBox(height: 12),
                    FilledButton(onPressed: _load, child: const Text('Reintentar')),
                  ],
                ),
              ),
            )
          : _form(),
    );
  }

  Widget _form() {
    final zones = <String, String>{
      for (final c in _clients)
        if (c.place.isNotEmpty) normalizarCliente(c.place): c.place,
    };
    final sortedZones = zones.values.toList()..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
    final group = _group;
    final withPhone = group.where((c) => c.phone != null).length;
    final sample = group.where((c) => c.phone != null).firstOrNull;
    final today = DateTime.now();
    return ListView(
      padding: const EdgeInsets.fromLTRB(12, 12, 12, 24),
      children: [
        Text('1 · A quién', style: Theme.of(context).textTheme.titleSmall),
        const SizedBox(height: 6),
        SegmentedButton<GroupBy>(
          key: const Key('grupo-por'),
          showSelectedIcon: false,
          segments: const [
            ButtonSegment(value: GroupBy.day, label: Text('Por día de visita')),
            ButtonSegment(value: GroupBy.zone, label: Text('Por zona')),
          ],
          selected: {_by},
          onSelectionChanged: (v) => setState(() => _by = v.first),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 6,
          runSpacing: 4,
          children: _by == GroupBy.day
              ? [
                  for (final d in diasVisita.entries)
                    FilterChip(
                      key: Key('dia-${d.key}'),
                      label: Text(d.value),
                      selected: _days.contains(d.key),
                      onSelected: (on) => setState(() => on ? _days.add(d.key) : _days.remove(d.key)),
                    ),
                ]
              : [
                  if (sortedZones.isEmpty) const Text('Los clientes no tienen zona cargada.'),
                  for (final z in sortedZones)
                    FilterChip(
                      key: Key('zona-$z'),
                      label: Text(z),
                      selected: _zones.contains(z),
                      onSelected: (on) => setState(() => on ? _zones.add(z) : _zones.remove(z)),
                    ),
                ],
        ),
        if (widget.isAdmin)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: SegmentedButton<OwnerFilter>(
              key: const Key('grupo-de-quien'),
              showSelectedIcon: false,
              segments: const [
                ButtonSegment(value: OwnerFilter.all, label: Text('Todos')),
                ButtonSegment(value: OwnerFilter.mine, label: Text('Mis clientes')),
                ButtonSegment(value: OwnerFilter.sellers, label: Text('De preventistas')),
              ],
              selected: {_owner},
              onSelectionChanged: (v) => setState(() => _owner = v.first),
            ),
          ),
        CheckboxListTile(
          key: const Key('solo-venta-directa'),
          contentPadding: EdgeInsets.zero,
          dense: true,
          value: _onlyDirect,
          onChanged: (v) => setState(() => _onlyDirect = v ?? false),
          title: const Text('Solo los de venta directa'),
        ),
        Text(
          '${group.length} ${group.length == 1 ? 'cliente' : 'clientes'}'
          '${group.length == withPhone ? '' : ' · ${group.length - withPhone} sin celular (no se les manda)'}',
          key: const Key('cuantos-grupo'),
          style: Theme.of(context).textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w600),
        ),
        const SizedBox(height: 14),
        Text('2 · Mensaje y catálogo', style: Theme.of(context).textTheme.titleSmall),
        const SizedBox(height: 6),
        MessageSetupCard(
          setup: _setup,
          templates: _templates,
          catalogs: _catalogs,
          isAdmin: widget.isAdmin,
          api: widget.api,
          onChanged: (s) => setState(() => _setup = s),
          onTemplatesChanged: _reloadTemplates,
        ),
        if (sample != null) ...[
          const SizedBox(height: 12),
          Text('Así le llega a ${sample.name}', style: Theme.of(context).textTheme.bodySmall),
          const SizedBox(height: 4),
          Container(
            key: const Key('vista-previa'),
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: Theme.of(context).colorScheme.surfaceContainerHighest,
              borderRadius: BorderRadius.circular(10),
            ),
            child: Text(
              renderMessage(
                _setup.text,
                sample,
                today: today,
                link: _setup.choice == CatalogChoice.none ? null : '(enlace del catálogo)',
              ),
            ),
          ),
        ],
        const SizedBox(height: 14),
        FilledButton.icon(
          key: const Key('empezar-envio'),
          onPressed: withPhone == 0 || _setup.text.trim().isEmpty
              ? null
              : () => Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (_) => SendQueuePage(
                      clients: [for (final c in group) if (c.phone != null) c],
                      setup: _setup,
                      isAdmin: widget.isAdmin,
                      api: widget.api,
                      launch: widget.launch,
                    ),
                  ),
                ),
          icon: const Icon(Icons.send_outlined),
          label: Text('Empezar envío · $withPhone'),
        ),
        const SizedBox(height: 6),
        Text(
          'Se abre WhatsApp con cada uno y el mensaje escrito: tocás Enviar y volvés para el siguiente.',
          textAlign: TextAlign.center,
          style: Theme.of(context).textTheme.bodySmall,
        ),
      ],
    );
  }
}

/// La tanda: uno por uno, con el siguiente resaltado.
class SendQueuePage extends StatefulWidget {
  const SendQueuePage({
    super.key,
    required this.clients,
    required this.setup,
    required this.isAdmin,
    this.api = const ContactApi(),
    this.launch = launchWhatsAppLink,
  });
  final List<ContactClient> clients;
  final SendSetup setup;
  final bool isAdmin;
  final ContactApi api;
  final WhatsAppLauncher launch;

  @override
  State<SendQueuePage> createState() => _SendQueuePageState();
}

class _SendQueuePageState extends State<SendQueuePage> {
  late List<ContactClient> _clients = widget.clients;

  int get _sent => _clients.where((c) => c.sent).length;

  void _replace(ContactClient updated) =>
      setState(() => _clients = [for (final c in _clients) c.id == updated.id ? updated : c]);

  Future<void> _send(ContactClient c) async {
    final ok = await sendContactMessage(
      context,
      c,
      widget.setup,
      today: DateTime.now(),
      isAdmin: widget.isAdmin,
      api: widget.api,
      launch: widget.launch,
    );
    if (ok) _replace(c.copyWith(done: {...c.done, 'enviado'}));
  }

  Future<void> _mark(ContactClient c, String state, bool remove) async {
    if (state == 'enviado' && !remove) return _send(c);
    try {
      await widget.api.mark(c.id, state, remove: remove);
      final done = {...c.done};
      remove ? done.remove(state) : done.add(state);
      _replace(c.copyWith(done: done));
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Sin señal: no se guardó.')));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final next = _clients.where((c) => !c.sent).firstOrNull;
    return Scaffold(
      appBar: AppBar(
        title: Text('Enviados $_sent de ${_clients.length}'),
        actions: const [ContactHelpButton(topic: ContactGuide.group)],
      ),
      body: ListView(
        children: [
          if (next != null)
            Padding(
              padding: const EdgeInsets.all(12),
              child: FilledButton.icon(
                key: const Key('enviar-siguiente'),
                onPressed: () => _send(next),
                icon: const Icon(Icons.chat_outlined),
                label: Text('Enviar al siguiente: ${next.name}'),
              ),
            )
          else
            const Padding(
              padding: EdgeInsets.all(16),
              child: Text('Listo: se mandó a todos.', textAlign: TextAlign.center),
            ),
          for (final c in _clients)
            ContactRow(
              client: c,
              highlight: c.id == next?.id,
              showSeller: widget.isAdmin,
              onSend: () => _send(c),
              onMark: (state, remove) => _mark(c, state, remove),
            ),
        ],
      ),
    );
  }
}
