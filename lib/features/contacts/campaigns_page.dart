import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;

import '../../core/app_theme.dart';
import '../../core/network_status.dart' show describeSavedAt, isUncertainRequestError;
import '../../core/whatsapp_link.dart';
import '../catalog/new_general_catalog_page.dart';
import '../clients/client_filters.dart';
import 'contact_data.dart';
import 'contact_guide_page.dart';
import 'contact_send.dart';

String _errorText(Object error) => error is PostgrestException
    ? error.message
    : isUncertainRequestError(error)
    ? 'Sin conexión. Probá de nuevo cuando haya señal.'
    : 'No se pudo: $error';

/// Campañas: las propias (el administrador ve todas).
class CampaignsPage extends StatefulWidget {
  const CampaignsPage({super.key, required this.isAdmin, this.api = const ContactApi(), this.launch = launchWhatsAppLink});
  final bool isAdmin;
  final ContactApi api;
  final WhatsAppLauncher launch;

  @override
  State<CampaignsPage> createState() => _CampaignsPageState();
}

class _CampaignsPageState extends State<CampaignsPage> {
  List<Campaign>? _list;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final list = await widget.api.campaigns();
      if (mounted) {
        setState(() {
          _list = list;
          _error = null;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _error = _errorText(e));
    }
  }

  Future<void> _open(Widget page) async {
    await Navigator.of(context).push(MaterialPageRoute(builder: (_) => page));
    await _load();
  }

  Future<void> _create() => _open(CampaignEditPage(isAdmin: widget.isAdmin, api: widget.api, launch: widget.launch));

  @override
  Widget build(BuildContext context) {
    final list = _list;
    final active = list?.where((c) => c.active).toList() ?? const [];
    final past = list?.where((c) => !c.active).toList() ?? const [];
    return Scaffold(
      appBar: AppBar(
        title: const Text('Campañas'),
        actions: const [ContactHelpButton(topic: ContactGuide.campaignBuild)],
      ),
      body: list == null
          ? Center(
              child: _error == null
                  ? const CircularProgressIndicator()
                  : Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(_error!, textAlign: TextAlign.center),
                        const SizedBox(height: 12),
                        FilledButton(onPressed: _load, child: const Text('Reintentar')),
                      ],
                    ),
            )
          : RefreshIndicator(
              onRefresh: _load,
              child: ListView(
                padding: const EdgeInsets.only(bottom: 24),
                children: [
                  Padding(
                    padding: const EdgeInsets.all(12),
                    child: FilledButton.icon(
                      key: const Key('armar-campania'),
                      onPressed: _create,
                      icon: const Icon(Icons.add),
                      label: const Text('Armar campaña'),
                    ),
                  ),
                  if (list.isEmpty)
                    const Padding(
                      padding: EdgeInsets.all(16),
                      child: Text(
                        'Una campaña es un catálogo general con un mensaje, para los clientes que elijas '
                        '(por día de visita, zona, localidad, o los que hace mucho que no compran). '
                        'Se ve quién lo abrió y quién pidió.',
                      ),
                    ),
                  for (final c in active) _tile(c),
                  if (past.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
                      child: Text('Anteriores', style: Theme.of(context).textTheme.titleSmall),
                    ),
                  for (final c in past) _tile(c),
                ],
              ),
            ),
    );
  }

  Widget _tile(Campaign c) {
    final when = c.state == 'terminada'
        ? 'terminada'
        : c.active
        ? (c.expiresAt == null ? 'activa' : 'vence ${describeSavedAt(c.expiresAt!)}')
        : 'el catálogo venció';
    return ListTile(
      key: Key('campania-${c.id}'),
      title: Text(c.name),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            [
              when,
              '${c.sent} de ${c.total} enviados',
              if (c.opened > 0) '${c.opened} lo abrieron',
              if (c.ordered > 0) '${c.ordered} pidieron',
              if (widget.isAdmin && c.creator != null) c.creator!,
            ].join(' · '),
          ),
          if (c.active && c.total > 0)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: LinearProgressIndicator(value: c.sent / c.total, minHeight: 5),
            ),
        ],
      ),
      onTap: () => _open(CampaignDetailPage(campaignId: c.id, isAdmin: widget.isAdmin, api: widget.api, launch: widget.launch)),
    );
  }
}

/// Armar o cambiar una campaña: nombre, catálogo general, mensaje y clientes (con ayudas para agregarlos).
class CampaignEditPage extends StatefulWidget {
  const CampaignEditPage({
    super.key,
    required this.isAdmin,
    this.editing,
    this.repeatFrom,
    this.api = const ContactApi(),
    this.launch = launchWhatsAppLink,
  });
  final bool isAdmin;

  /// Cambiar una que ya existe.
  final CampaignDetail? editing;

  /// Repetir: mismo nombre, mensaje y clientes, con otro catálogo.
  final CampaignDetail? repeatFrom;
  final ContactApi api;
  final WhatsAppLauncher launch;

  @override
  State<CampaignEditPage> createState() => _CampaignEditPageState();
}

class _CampaignEditPageState extends State<CampaignEditPage> {
  late final _name = TextEditingController(text: (widget.editing ?? widget.repeatFrom)?.campaign.name ?? '');
  List<SendableCatalog> _catalogs = const [];
  List<MessageTemplate> _templates = const [];
  List<ContactClient> _candidates = const [];
  String? _catalogId;
  SendSetup _setup = const SendSetup(choice: CatalogChoice.none);
  final _selected = <String>[];
  final _original = <String>{};
  ModeFilter _mode = ModeFilter.all;
  OwnerFilter _owner = OwnerFilter.all;
  bool _loading = true;
  bool _saving = false;

  /// Cómo le vendemos y, para el administrador, de quién es el cliente.
  bool _fits(ContactClient c) => matchesMode(c, _mode) && matchesOwner(c, _owner, widget.api.userId);
  String? _error;

  Map<String, ContactClient> get _byId => {for (final c in _candidates) c.id: c};

  @override
  void initState() {
    super.initState();
    final from = widget.editing ?? widget.repeatFrom;
    if (from != null) {
      _selected.addAll(from.clients.map((c) => c.client.id));
      _setup = SendSetup(choice: CatalogChoice.none, text: from.campaign.message);
    }
    if (widget.editing != null) {
      _original.addAll(_selected);
      _catalogId = widget.editing!.campaign.catalogId;
    }
    _load();
  }

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final results = await Future.wait<Object>([widget.api.catalogs(), widget.api.templates(), widget.api.candidates()]);
      if (!mounted) return;
      setState(() {
        _catalogs = (results[0] as List<SendableCatalog>).where((c) => c.token != null).toList();
        _templates = results[1] as List<MessageTemplate>;
        _candidates = results[2] as List<ContactClient>;
        if (_setup.text.isEmpty) _setup = initialSetup(_templates).copyWith(choice: CatalogChoice.none);
        if (_catalogId != null && !_catalogs.any((c) => c.id == _catalogId)) _catalogId = null;
        _loading = false;
      });
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = _errorText(e);
          _loading = false;
        });
      }
    }
  }

  Future<void> _reloadTemplates(String? selectId) async {
    final list = await widget.api.templates();
    if (!mounted) return;
    setState(() {
      _templates = list;
      final chosen = list.where((t) => t.id == selectId).firstOrNull;
      if (chosen != null) _setup = _setup.copyWith(templateId: chosen.id, templateName: chosen.name, text: chosen.text);
    });
  }

  Future<void> _newCatalog() async {
    final created = await Navigator.of(context).push<GeneratedGeneralCatalog>(
      MaterialPageRoute(builder: (_) => const NewGeneralCatalogPage()),
    );
    if (created == null || !mounted) return;
    final list = await widget.api.catalogs();
    if (!mounted) return;
    setState(() {
      _catalogs = list.where((c) => c.token != null).toList();
      _catalogId = created.id;
    });
  }

  void _add(Iterable<ContactClient> clients) {
    var n = 0;
    setState(() {
      for (final c in clients) {
        if (!_fits(c) || _selected.contains(c.id)) continue;
        _selected.add(c.id);
        n++;
      }
    });
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(n == 0 ? 'No había clientes nuevos para agregar.' : 'Se agregaron $n.')),
    );
  }

  /// Ayuda genérica: elegir valores (días, zonas o localidades) y agregar los clientes que coinciden.
  Future<void> _pick<T>(String title, Map<T, String> options, bool Function(ContactClient c, Set<T> chosen) test) async {
    final chosen = <T>{};
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (context) => StatefulBuilder(
        builder: (context, setLocal) {
          final matches = _candidates.where((c) => _fits(c) && test(c, chosen)).length;
          return SafeArea(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(title, style: Theme.of(context).textTheme.titleMedium),
                  const SizedBox(height: 8),
                  Flexible(
                    child: SingleChildScrollView(
                      child: Wrap(
                        spacing: 6,
                        runSpacing: 4,
                        children: [
                          for (final o in options.entries)
                            FilterChip(
                              label: Text(o.value),
                              selected: chosen.contains(o.key),
                              onSelected: (on) => setLocal(() => on ? chosen.add(o.key) : chosen.remove(o.key)),
                            ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  FilledButton(
                    key: const Key('agregar-elegidos'),
                    onPressed: chosen.isEmpty
                        ? null
                        : () {
                            Navigator.pop(context);
                            _add(_candidates.where((c) => test(c, chosen)));
                          },
                    child: Text('Agregar $matches'),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Future<void> _search() async {
    final query = TextEditingController();
    final chosen = <String>{};
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (context) => StatefulBuilder(
        builder: (context, setLocal) {
          final q = normalizarCliente(query.text);
          final list = _candidates
              .where((c) => !_selected.contains(c.id) && _fits(c))
              .where((c) => q.isEmpty || normalizarCliente('${c.name} ${c.owner ?? ''} ${c.place}').contains(q))
              .take(60)
              .toList();
          return SafeArea(
            child: SizedBox(
              height: MediaQuery.of(context).size.height * 0.8,
              child: Column(
                children: [
                  Padding(
                    padding: const EdgeInsets.all(12),
                    child: TextField(
                      controller: query,
                      autofocus: true,
                      onChanged: (_) => setLocal(() {}),
                      decoration: const InputDecoration(
                        prefixIcon: Icon(Icons.search),
                        hintText: 'Nombre, dueño o zona',
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                    ),
                  ),
                  Expanded(
                    child: ListView(
                      children: [
                        for (final c in list)
                          CheckboxListTile(
                            dense: true,
                            value: chosen.contains(c.id),
                            onChanged: (v) => setLocal(() => v == true ? chosen.add(c.id) : chosen.remove(c.id)),
                            title: Text(c.name),
                            subtitle: Text([if (c.place.isNotEmpty) c.place, nombreDiaVisita(c.visitDay)].join(' · ')),
                          ),
                      ],
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.all(12),
                    child: FilledButton(
                      onPressed: chosen.isEmpty
                          ? null
                          : () {
                              Navigator.pop(context);
                              setState(() => _selected.addAll(chosen.where((id) => !_selected.contains(id))));
                            },
                      child: Text('Agregar ${chosen.length}'),
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
    query.dispose();
  }

  Future<void> _save() async {
    if (_name.text.trim().isEmpty) return _say('Poné un nombre para reconocerla.');
    if (_catalogId == null) return _say('Elegí o creá un catálogo general.');
    if (_selected.isEmpty) return _say('Agregá al menos un cliente.');
    setState(() => _saving = true);
    try {
      final editing = widget.editing;
      final id = await widget.api.saveCampaign(
        id: editing?.campaign.id,
        name: _name.text.trim(),
        catalogId: _catalogId,
        message: _setup.text,
        add: _selected.where((id) => !_original.contains(id)).toList(),
        remove: _original.where((id) => !_selected.contains(id)).toList(),
      );
      if (!mounted) return;
      if (editing != null) {
        Navigator.of(context).pop(true);
      } else {
        await Navigator.of(context).pushReplacement(
          MaterialPageRoute(
            builder: (_) => CampaignDetailPage(campaignId: id, isAdmin: widget.isAdmin, api: widget.api, launch: widget.launch),
          ),
        );
      }
    } catch (e) {
      _say(_errorText(e));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  void _say(String text) {
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  @override
  Widget build(BuildContext context) {
    final title = widget.editing != null ? 'Cambiar campaña' : 'Armar campaña';
    if (_loading) return Scaffold(appBar: AppBar(title: Text(title), actions: const [ContactHelpButton(topic: ContactGuide.campaignBuild)]), body: const Center(child: CircularProgressIndicator()));
    if (_error != null) {
      return Scaffold(
        appBar: AppBar(title: Text(title), actions: const [ContactHelpButton(topic: ContactGuide.campaignBuild)]),
        body: Center(child: Padding(padding: const EdgeInsets.all(24), child: Text(_error!, textAlign: TextAlign.center))),
      );
    }
    final byId = _byId;
    final zones = <String, String>{
      for (final c in _candidates)
        if ((c.zone ?? '').trim().isNotEmpty) normalizarCliente(c.zone): c.zone!.trim(),
    };
    final localities = <String, String>{
      for (final c in _candidates)
        if ((c.locality ?? '').trim().isNotEmpty) normalizarCliente(c.locality): c.locality!.trim(),
    };
    final ownName = (widget.editing ?? widget.repeatFrom)?.campaign.name;
    final tonos = Tonos.of(context);
    return Scaffold(
      appBar: AppBar(title: Text(title), actions: const [ContactHelpButton(topic: ContactGuide.campaignBuild)]),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(12, 12, 12, 96),
        children: [
          TextField(
            key: const Key('nombre-campania'),
            controller: _name,
            maxLength: 60,
            decoration: const InputDecoration(
              labelText: 'Nombre (para reconocerla; el cliente no lo ve)',
              border: OutlineInputBorder(),
            ),
          ),
          Text('Catálogo general', style: Theme.of(context).textTheme.titleSmall),
          const SizedBox(height: 6),
          if (_catalogs.isEmpty)
            const Text('No tenés catálogos generales vigentes con el enlace guardado. Creá uno nuevo.')
          else
            DropdownButtonFormField<String>(
              key: const Key('catalogo-campania'),
              initialValue: _catalogId,
              isExpanded: true,
              hint: const Text('Elegí un catálogo'),
              decoration: const InputDecoration(border: OutlineInputBorder(), isDense: true),
              items: [
                for (final c in _catalogs)
                  DropdownMenuItem(
                    value: c.id,
                    child: Text(
                      '${c.name}${c.expiresAt == null ? '' : ' · vence ${describeSavedAt(c.expiresAt!)}'}',
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
              ],
              onChanged: (id) => setState(() => _catalogId = id),
            ),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              key: const Key('nuevo-catalogo-campania'),
              onPressed: _newCatalog,
              icon: const Icon(Icons.add),
              label: const Text('Crear un catálogo nuevo'),
            ),
          ),
          const SizedBox(height: 4),
          MessageSetupCard(
            setup: _setup,
            templates: _templates,
            catalogs: const [],
            showCatalog: false,
            isAdmin: widget.isAdmin,
            api: widget.api,
            onChanged: (s) => setState(() => _setup = s),
            onTemplatesChanged: _reloadTemplates,
          ),
          if (!_setup.text.contains('{enlace}'))
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text('El mensaje no tiene {enlace}: el enlace del catálogo se agrega al final.',
                  style: Theme.of(context).textTheme.bodySmall),
            ),
          const SizedBox(height: 16),
          Text('Clientes · ${_selected.length}', style: Theme.of(context).textTheme.titleSmall),
          const SizedBox(height: 6),
          SegmentedButton<ModeFilter>(
            key: const Key('modo-campania'),
            showSelectedIcon: false,
            segments: const [
              ButtonSegment(value: ModeFilter.all, label: Text('Todos')),
              ButtonSegment(value: ModeFilter.presale, label: Text('Preventa')),
              ButtonSegment(value: ModeFilter.direct, label: Text('Venta directa')),
            ],
            selected: {_mode},
            onSelectionChanged: (v) => setState(() => _mode = v.first),
          ),
          if (widget.isAdmin) ...[
            const SizedBox(height: 6),
            SegmentedButton<OwnerFilter>(
              key: const Key('campania-de-quien'),
              showSelectedIcon: false,
              segments: const [
                ButtonSegment(value: OwnerFilter.all, label: Text('Todos')),
                ButtonSegment(value: OwnerFilter.mine, label: Text('Mis clientes')),
                ButtonSegment(value: OwnerFilter.sellers, label: Text('De preventistas')),
              ],
              selected: {_owner},
              onSelectionChanged: (v) => setState(() => _owner = v.first),
            ),
          ],
          const SizedBox(height: 6),
          Wrap(
            spacing: 6,
            runSpacing: 4,
            children: [
              ActionChip(
                key: const Key('agregar-dia'),
                avatar: const Icon(Icons.add, size: 16),
                label: const Text('Día de visita'),
                onPressed: () => _pick<int>('Agregar por día de visita', diasVisita, (c, s) => s.contains(c.visitDay)),
              ),
              ActionChip(
                key: const Key('agregar-zona'),
                avatar: const Icon(Icons.add, size: 16),
                label: const Text('Zona'),
                onPressed: () => _pick<String>('Agregar por zona', zones, (c, s) => s.contains(normalizarCliente(c.zone))),
              ),
              ActionChip(
                key: const Key('agregar-localidad'),
                avatar: const Icon(Icons.add, size: 16),
                label: const Text('Localidad'),
                onPressed: () =>
                    _pick<String>('Agregar por localidad', localities, (c, s) => s.contains(normalizarCliente(c.locality))),
              ),
              ActionChip(
                key: const Key('agregar-sin-compra'),
                avatar: const Icon(Icons.add, size: 16),
                label: const Text('No compran hace…'),
                onPressed: () => _pick<int>(
                  'Agregar los que no compran hace',
                  const {15: '15 días o más', 30: '30 días o más', 60: '60 días o más'},
                  (c, s) => s.isNotEmpty && notOrderedSince(c, s.reduce((a, b) => a < b ? a : b)),
                ),
              ),
              ActionChip(
                key: const Key('agregar-buscar'),
                avatar: const Icon(Icons.search, size: 16),
                label: const Text('Buscar uno'),
                onPressed: _search,
              ),
              if (_selected.isNotEmpty)
                ActionChip(
                  label: const Text('Quitar todos'),
                  onPressed: () => setState(_selected.clear),
                ),
            ],
          ),
          const SizedBox(height: 6),
          for (final id in _selected)
            if (byId[id] case final c?)
              ListTile(
                key: Key('elegido-$id'),
                dense: true,
                contentPadding: EdgeInsets.zero,
                title: Text(c.name),
                subtitle: Wrap(
                  spacing: 6,
                  children: [
                    Text([
                      if (c.place.isNotEmpty) c.place,
                      if (c.visitDay != null) nombreDiaVisita(c.visitDay),
                      lastOrderText(c.lastOrder),
                    ].join(' · ')),
                    if (c.phone == null) Text('sin celular', style: TextStyle(color: tonos.etiquetaRoja.$2)),
                    for (final other in c.inCampaigns.where((n) => n != ownName))
                      Text('ya está en "$other"', style: TextStyle(color: tonos.etiquetaAmarilla.$2)),
                  ],
                ),
                trailing: IconButton(
                  tooltip: 'Quitar',
                  icon: const Icon(Icons.close),
                  onPressed: () => setState(() => _selected.remove(id)),
                ),
              ),
        ],
      ),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: FilledButton(
            key: const Key('guardar-campania'),
            onPressed: _saving ? null : _save,
            child: Text(widget.editing != null ? 'Guardar cambios' : 'Guardar y empezar a enviar'),
          ),
        ),
      ),
    );
  }
}

/// Una campaña: enviar uno por uno y ver quién lo abrió y quién pidió.
class CampaignDetailPage extends StatefulWidget {
  const CampaignDetailPage({
    super.key,
    required this.campaignId,
    required this.isAdmin,
    this.api = const ContactApi(),
    this.launch = launchWhatsAppLink,
  });
  final String campaignId;
  final bool isAdmin;
  final ContactApi api;
  final WhatsAppLauncher launch;

  @override
  State<CampaignDetailPage> createState() => _CampaignDetailPageState();
}

class _CampaignDetailPageState extends State<CampaignDetailPage> {
  CampaignDetail? _detail;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final d = await widget.api.campaign(widget.campaignId);
      if (mounted) {
        setState(() {
          _detail = d;
          _error = null;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _error = _errorText(e));
    }
  }

  void _say(String text) {
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  Future<void> _send(CampaignClient cc) async {
    final d = _detail;
    if (d == null) return;
    final camp = d.campaign;
    if (!camp.active) return _say('La campaña ${camp.state == 'terminada' ? 'está terminada' : 'venció'}.');
    final token = camp.token;
    if (token == null) return _say('Este catálogo no tiene el enlace guardado. Tocá Cambiar y elegí o creá otro.');
    final phone = cc.client.phone;
    if (phone == null) return _say('${cc.client.name} no tiene un celular cargado.');
    final link = campaignLink(generalCatalogLink(token), cc.ref);
    final template = camp.message.trim().isEmpty ? '{enlace}' : camp.message;
    var text = renderMessage(template, cc.client, today: DateTime.now(), link: link);
    if (!template.contains('{enlace}')) text = '$text\n$link';
    bool opened;
    try {
      opened = await widget.launch(whatsAppLink(phone, text: text));
    } catch (_) {
      opened = false;
    }
    if (!opened) return _say('No se pudo abrir WhatsApp.');
    try {
      await widget.api.campaignSent(camp.id, cc.client.id);
    } catch (_) {
      _say('Se abrió WhatsApp, pero sin señal no se guardó que se mandó.');
    }
    if (!mounted) return;
    setState(() {
      _detail = CampaignDetail(camp, [for (final x in d.clients) x.client.id == cc.client.id ? x.markSent() : x]);
    });
  }

  Future<void> _menu(String action) async {
    final d = _detail;
    if (d == null) return;
    switch (action) {
      case 'editar':
        final changed = await Navigator.of(context).push<bool>(
          MaterialPageRoute(
            builder: (_) => CampaignEditPage(isAdmin: widget.isAdmin, editing: d, api: widget.api, launch: widget.launch),
          ),
        );
        if (changed == true) await _load();
      case 'repetir':
        await Navigator.of(context).push(
          MaterialPageRoute(
            builder: (_) => CampaignEditPage(isAdmin: widget.isAdmin, repeatFrom: d, api: widget.api, launch: widget.launch),
          ),
        );
      case 'terminar':
      case 'reabrir':
        try {
          await widget.api.finishCampaign(d.campaign.id, finish: action == 'terminar');
          await _load();
        } catch (e) {
          _say(_errorText(e));
        }
      case 'borrar':
        final ok = await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            title: Text('¿Borrar "${d.campaign.name}"?'),
            content: const Text('Se borra la campaña y su seguimiento. El catálogo general sigue igual.'),
            actions: [
              TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancelar')),
              FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Borrar')),
            ],
          ),
        );
        if (ok != true) return;
        try {
          await widget.api.deleteCampaign(d.campaign.id);
          if (mounted) Navigator.of(context).pop();
        } catch (e) {
          _say(_errorText(e));
        }
    }
  }

  @override
  Widget build(BuildContext context) {
    final d = _detail;
    return Scaffold(
      appBar: AppBar(
        title: Text(d?.campaign.name ?? 'Campaña'),
        actions: [
          const ContactHelpButton(topic: ContactGuide.campaignSend),
          if (d != null)
            PopupMenuButton<String>(
              key: const Key('menu-campania'),
              onSelected: _menu,
              itemBuilder: (_) => [
                const PopupMenuItem(value: 'editar', child: Text('Cambiar clientes o mensaje')),
                const PopupMenuItem(value: 'repetir', child: Text('Repetir con otro catálogo')),
                if (d.campaign.state == 'terminada')
                  const PopupMenuItem(value: 'reabrir', child: Text('Reabrir'))
                else
                  const PopupMenuItem(value: 'terminar', child: Text('Terminar')),
                const PopupMenuItem(value: 'borrar', child: Text('Borrar')),
              ],
            ),
        ],
      ),
      body: d == null
          ? Center(child: _error == null ? const CircularProgressIndicator() : Text(_error!, textAlign: TextAlign.center))
          : RefreshIndicator(onRefresh: _load, child: _body(d)),
    );
  }

  Widget _body(CampaignDetail d) {
    final camp = d.campaign;
    final sent = d.clients.where((c) => c.sent).length;
    final opened = d.clients.where((c) => c.opens > 0).length;
    final ordered = d.clients.where((c) => c.ordered).length;
    final next = camp.active ? d.clients.where((c) => !c.sent && c.client.phone != null).firstOrNull : null;
    Widget metric(String value, String label) => Expanded(
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 8),
        decoration: BoxDecoration(
          color: Theme.of(context).colorScheme.surfaceContainerHighest,
          borderRadius: BorderRadius.circular(10),
        ),
        child: Column(
          children: [
            Text(value, style: Theme.of(context).textTheme.titleLarge),
            Text(label, style: Theme.of(context).textTheme.bodySmall),
          ],
        ),
      ),
    );
    return ListView(
      padding: const EdgeInsets.only(bottom: 24),
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 12, 12, 0),
          child: Text(
            [
              camp.catalogName ?? 'sin catálogo',
              switch (camp.state) {
                'terminada' => 'terminada',
                'vencida' => 'el catálogo venció',
                _ => camp.expiresAt == null ? 'activa' : 'vence ${describeSavedAt(camp.expiresAt!)}',
              },
            ].join(' · '),
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ),
        Padding(
          padding: const EdgeInsets.all(12),
          child: Row(
            children: [
              metric('$sent/${d.clients.length}', 'enviados'),
              const SizedBox(width: 6),
              metric('$opened', 'lo abrieron'),
              const SizedBox(width: 6),
              metric('$ordered', 'pidieron'),
            ],
          ),
        ),
        if (next != null)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: FilledButton.icon(
              key: const Key('campania-siguiente'),
              onPressed: () => _send(next),
              icon: const Icon(Icons.chat_outlined),
              label: Text('Enviar al siguiente: ${next.client.name}', overflow: TextOverflow.ellipsis),
            ),
          ),
        const SizedBox(height: 6),
        for (final cc in d.clients) _row(cc, camp.active),
      ],
    );
  }

  Widget _row(CampaignClient cc, bool active) {
    final tonos = Tonos.of(context);
    final status = !cc.sent
        ? 'falta'
        : cc.opens > 0
        ? 'lo abrió ${cc.opens == 1 ? '1 vez' : '${cc.opens} veces'}'
              '${cc.lastOpen == null ? '' : ' · ${describeSavedAt(cc.lastOpen!)}'}'
        : 'enviado, no lo abrió';
    return ListTile(
      key: Key('campania-cliente-${cc.client.id}'),
      title: Text(cc.client.name),
      subtitle: Wrap(
        spacing: 6,
        children: [
          Text([if (cc.client.place.isNotEmpty) cc.client.place, status].join(' · ')),
          if (cc.client.phone == null) Text('sin celular', style: TextStyle(color: tonos.etiquetaRoja.$2)),
          if (!cc.sent && cc.contactedToday)
            Text('ya le escribieron hoy', style: TextStyle(color: tonos.etiquetaAmarilla.$2)),
          for (final o in cc.others) Text('también en "$o"', style: TextStyle(color: tonos.etiquetaAmarilla.$2)),
        ],
      ),
      trailing: cc.ordered
          ? Text('Pidió', style: TextStyle(color: tonos.etiquetaVerde.$2, fontWeight: FontWeight.w600))
          : !active || cc.client.phone == null
          ? null
          : cc.sent
          ? IconButton(
              tooltip: 'Volver a mandar',
              icon: const Icon(Icons.replay),
              onPressed: () => _send(cc),
            )
          : OutlinedButton(
              key: Key('campania-enviar-${cc.client.id}'),
              onPressed: () => _send(cc),
              child: const Text('Enviar'),
            ),
    );
  }
}
