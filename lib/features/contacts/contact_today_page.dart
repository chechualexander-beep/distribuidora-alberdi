import 'package:flutter/material.dart';

import '../../core/network_status.dart' show isUncertainRequestError;
import '../../core/whatsapp_link.dart';
import '../clients/client_filters.dart';
import 'campaigns_page.dart';
import 'contact_data.dart';
import 'contact_guide_page.dart';
import 'contact_send.dart';
import 'group_send_page.dart';

enum _Show { all, pending, done }

/// "Contactar hoy": los que se visitan hoy y los de venta directa que se visitan mañana (avisarles hoy).
class ContactTodayPage extends StatefulWidget {
  const ContactTodayPage({
    super.key,
    required this.isAdmin,
    this.canCampaigns = false,
    this.api = const ContactApi(),
    this.launch = launchWhatsAppLink,
  });
  final bool isAdmin;

  /// Administrador o preventista habilitado para catálogos generales.
  final bool canCampaigns;
  final ContactApi api;
  final WhatsAppLauncher launch;

  @override
  State<ContactTodayPage> createState() => _ContactTodayPageState();
}

class _ContactTodayPageState extends State<ContactTodayPage> {
  ContactApi get _api => widget.api;
  ContactDay? _day;
  List<MessageTemplate> _templates = const [];
  List<SendableCatalog> _catalogs = const [];
  SendSetup _setup = const SendSetup();
  String? _error;
  bool _loading = true;
  _Show _show = _Show.all;
  String? _seller; // administrador: filtrar por preventista
  bool _setupOpen = false;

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
      final results = await Future.wait<Object>([
        _api.day(),
        _api.templates(),
        _api.catalogs(),
      ]);
      if (!mounted) return;
      setState(() {
        _day = results[0] as ContactDay;
        _templates = results[1] as List<MessageTemplate>;
        _catalogs = results[2] as List<SendableCatalog>;
        if (_setup.text.isEmpty && _setup.templateId == null) _setup = initialSetup(_templates);
      });
    } catch (error) {
      if (mounted) {
        setState(() => _error = isUncertainRequestError(error)
            ? 'Sin conexión y sin una copia guardada. Probá de nuevo cuando haya señal.'
            : 'No se pudo leer la lista: $error');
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
      if (chosen != null) {
        _setup = _setup.copyWith(templateId: chosen.id, templateName: chosen.name, text: chosen.text);
      } else if (!list.any((t) => t.id == _setup.templateId)) {
        _setup = initialSetup(list);
      }
    });
  }

  void _replace(ContactClient updated) {
    final day = _day;
    if (day == null) return;
    List<ContactClient> swap(List<ContactClient> l) => [for (final c in l) c.id == updated.id ? updated : c];
    setState(() {
      _day = ContactDay(
        today: day.today,
        nextVisit: day.nextVisit,
        visit: swap(day.visit),
        notify: swap(day.notify),
        withoutDay: day.withoutDay,
      );
    });
  }

  Future<void> _send(ContactClient client) async {
    final ok = await sendContactMessage(
      context,
      client,
      _setup,
      today: _day?.today ?? DateTime.now(),
      isAdmin: widget.isAdmin,
      api: _api,
      launch: widget.launch,
    );
    if (ok) _replace(client.copyWith(done: {...client.done, 'enviado'}));
  }

  Future<void> _mark(ContactClient client, String state, bool remove) async {
    if (state == 'enviado' && !remove) {
      await _send(client);
      return;
    }
    try {
      await _api.mark(client.id, state, remove: remove);
      final done = {...client.done};
      remove ? done.remove(state) : done.add(state);
      _replace(client.copyWith(done: done));
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Sin señal: no se guardó. Probá de nuevo.')),
        );
      }
    }
  }

  bool _visible(ContactClient c) =>
      (_seller == null || c.sellerId == _seller) &&
      switch (_show) {
        _Show.all => true,
        _Show.pending => !c.handled,
        _Show.done => c.handled,
      };

  String _dayName(DateTime d) => nombreDiaVisita(d.weekday).toLowerCase();

  @override
  Widget build(BuildContext context) {
    final day = _day;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Contactar clientes'),
        actions: [
          if (widget.canCampaigns)
            TextButton(
              key: const Key('abrir-campanias'),
              style: appBarTextStyle,
              onPressed: () async {
                await Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (_) => CampaignsPage(isAdmin: widget.isAdmin, api: widget.api, launch: widget.launch),
                  ),
                );
                await _load();
              },
              child: const Text('Campañas'),
            ),
          TextButton(
            key: const Key('abrir-grupo'),
            style: appBarTextStyle,
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute(builder: (_) => GroupSendPage(isAdmin: widget.isAdmin, api: widget.api, launch: widget.launch)),
            ),
            child: const Text('A un grupo'),
          ),
          const ContactHelpButton(topic: ContactGuide.today),
        ],
      ),
      body: _loading && day == null
          ? const Center(child: CircularProgressIndicator())
          : _error != null && day == null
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
          : RefreshIndicator(onRefresh: _load, child: _list(day!)),
    );
  }

  Widget _list(ContactDay day) {
    final all = day.all.where((c) => _seller == null || c.sellerId == _seller).toList();
    final pending = all.where((c) => !c.handled).length;
    final sellers = <String, String>{
      for (final c in day.all)
        if (c.sellerId != null) c.sellerId!: c.seller ?? 'Sin nombre',
    };
    final visit = day.visit.where(_visible).toList();
    final notify = day.notify.where(_visible).toList();
    return ListView(
      padding: const EdgeInsets.only(bottom: 24),
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 12, 12, 0),
          child: ExpansionTile(
            key: const Key('mensaje-y-catalogo'),
            initiallyExpanded: _setupOpen,
            onExpansionChanged: (v) => _setupOpen = v,
            tilePadding: const EdgeInsets.symmetric(horizontal: 8),
            shape: const Border(),
            title: const Text('Mensaje y catálogo'),
            subtitle: Text(_setup.detail, maxLines: 1, overflow: TextOverflow.ellipsis),
            children: [
              MessageSetupCard(
                setup: _setup,
                templates: _templates,
                catalogs: _catalogs,
                isAdmin: widget.isAdmin,
                api: widget.api,
                onChanged: (s) => setState(() => _setup = s),
                onTemplatesChanged: _reloadTemplates,
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 4, 12, 4),
          child: Wrap(
            spacing: 6,
            runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              ChoiceChip(
                label: Text('Todos ${all.length}'),
                selected: _show == _Show.all,
                onSelected: (_) => setState(() => _show = _Show.all),
              ),
              ChoiceChip(
                key: const Key('ver-faltan'),
                label: Text('Faltan $pending'),
                selected: _show == _Show.pending,
                onSelected: (_) => setState(() => _show = _Show.pending),
              ),
              ChoiceChip(
                label: Text('Hechos ${all.length - pending}'),
                selected: _show == _Show.done,
                onSelected: (_) => setState(() => _show = _Show.done),
              ),
              if (widget.isAdmin && sellers.length > 1)
                DropdownButton<String?>(
                  key: const Key('filtro-preventista'),
                  value: _seller,
                  hint: const Text('Todos los preventistas'),
                  underline: const SizedBox.shrink(),
                  items: [
                    const DropdownMenuItem(value: null, child: Text('Todos los preventistas')),
                    if (sellers.containsKey(_api.userId))
                      DropdownMenuItem(value: _api.userId, child: const Text('Mis clientes')),
                    for (final e in sellers.entries)
                      if (e.key != _api.userId) DropdownMenuItem(value: e.key, child: Text(e.value)),
                  ],
                  onChanged: (v) => setState(() => _seller = v),
                ),
            ],
          ),
        ),
        _header('Visitás hoy · ${_dayName(day.today)}', visit.length),
        if (visit.isEmpty) _empty(day.visit.isEmpty ? 'Nadie tiene el ${_dayName(day.today)} como día de visita.' : 'Nada para mostrar con este filtro.'),
        for (final c in visit) _row(c),
        _header('Avisar hoy · los visitás el ${_dayName(day.nextVisit)} (venta directa)', notify.length),
        if (notify.isEmpty)
          _empty(day.notify.isEmpty
              ? 'No hay clientes de venta directa con visita el ${_dayName(day.nextVisit)}.'
              : 'Nada para mostrar con este filtro.'),
        for (final c in notify) _row(c),
        if (day.withoutDay > 0)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
            child: Text(
              '${day.withoutDay} ${day.withoutDay == 1 ? 'cliente no tiene' : 'clientes no tienen'} día de visita: no aparecen acá. '
              'Se carga en la ficha de cada cliente (Clientes → filtro "Sin asignar").',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
      ],
    );
  }

  Widget _row(ContactClient c) => ContactRow(
    client: c,
    showSeller: widget.isAdmin && _seller == null,
    onSend: () => _send(c),
    onMark: (state, remove) => _mark(c, state, remove),
  );

  Widget _header(String text, int n) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 14, 16, 4),
    child: Row(
      children: [
        Expanded(child: Text(text, style: Theme.of(context).textTheme.titleSmall)),
        Text('$n', style: Theme.of(context).textTheme.titleSmall),
      ],
    ),
  );

  Widget _empty(String text) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
    child: Text(text, style: Theme.of(context).textTheme.bodySmall),
  );
}
