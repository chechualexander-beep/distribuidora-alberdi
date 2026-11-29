import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/app_theme.dart';
import '../../core/whatsapp_link.dart';
import '../catalog/new_general_catalog_page.dart' show generalCatalogLink;
import '../clients/client_filters.dart';
import 'contact_data.dart';

/// Qué se manda: el texto (de un mensaje guardado o escrito), y qué catálogo va.
class SendSetup {
  const SendSetup({this.templateId, this.templateName, this.text = '', this.choice = CatalogChoice.own, this.general});
  final String? templateId;
  final String? templateName;
  final String text;
  final CatalogChoice choice;
  final SendableCatalog? general;

  SendSetup copyWith({
    String? templateId,
    String? templateName,
    String? text,
    CatalogChoice? choice,
    SendableCatalog? general,
    bool clearTemplate = false,
  }) => SendSetup(
    templateId: clearTemplate ? null : templateId ?? this.templateId,
    templateName: clearTemplate ? null : templateName ?? this.templateName,
    text: text ?? this.text,
    choice: choice ?? this.choice,
    general: general ?? this.general,
  );

  /// Para la marca "enviado" (se ve en la planilla del día).
  String get detail {
    final name = templateName ?? 'Mensaje escrito';
    return switch (choice) {
      CatalogChoice.own => '$name · catálogo propio',
      CatalogChoice.general => '$name · ${general?.name ?? 'catálogo general'}',
      CatalogChoice.none => name,
    };
  }
}

/// Tarjeta "Mensaje y catálogo": elegir un mensaje guardado (o escribir uno), editarlo, guardarlo, y el catálogo.
class MessageSetupCard extends StatefulWidget {
  const MessageSetupCard({
    super.key,
    required this.setup,
    required this.templates,
    required this.catalogs,
    required this.onChanged,
    required this.onTemplatesChanged,
    this.api = const ContactApi(),
    this.isAdmin = false,
    this.showCatalog = true,
  });

  final SendSetup setup;
  final List<MessageTemplate> templates;
  final List<SendableCatalog> catalogs;
  final ValueChanged<SendSetup> onChanged;

  /// Se guardó o borró un mensaje: volver a leerlos (con el id del nuevo para elegirlo).
  final Future<void> Function(String? selectId) onTemplatesChanged;
  final ContactApi api;
  final bool isAdmin;

  /// false en las campañas (el catálogo se elige aparte).
  final bool showCatalog;

  @override
  State<MessageSetupCard> createState() => _MessageSetupCardState();
}

class _MessageSetupCardState extends State<MessageSetupCard> {
  late final TextEditingController _text = TextEditingController(text: widget.setup.text);

  @override
  void didUpdateWidget(covariant MessageSetupCard old) {
    super.didUpdateWidget(old);
    if (widget.setup.text != _text.text) _text.text = widget.setup.text;
  }

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  void _message(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  Future<void> _save() async {
    final current = widget.templates.where((t) => t.id == widget.setup.templateId).firstOrNull;
    final name = TextEditingController(text: current != null && current.mine ? current.name : '');
    var shared = current?.shared ?? false;
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setLocal) => AlertDialog(
          title: const Text('Guardar mensaje'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                key: const Key('nombre-mensaje'),
                controller: name,
                maxLength: 40,
                autofocus: true,
                decoration: const InputDecoration(labelText: 'Nombre (por ejemplo "Ofertas de gaseosas")'),
              ),
              if (widget.isAdmin)
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  value: shared,
                  onChanged: (v) => setLocal(() => shared = v),
                  title: const Text('Que lo vean los preventistas'),
                ),
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancelar')),
            FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Guardar')),
          ],
        ),
      ),
    );
    if (ok != true || name.text.trim().isEmpty) return;
    try {
      final id = await widget.api.save(
        id: current != null && current.mine && current.name == name.text.trim() ? current.id : null,
        name: name.text.trim(),
        text: _text.text,
        shared: shared,
      );
      await widget.onTemplatesChanged(id);
      _message('Mensaje guardado.');
    } on PostgrestException catch (e) {
      _message(e.message);
    } catch (_) {
      _message('No se pudo guardar (¿sin señal?).');
    }
  }

  Future<void> _delete(MessageTemplate t) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('¿Borrar "${t.name}"?'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancelar')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Borrar')),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await widget.api.delete(t.id);
      await widget.onTemplatesChanged(null);
    } on PostgrestException catch (e) {
      _message(e.message);
    } catch (_) {
      _message('No se pudo borrar (¿sin señal?).');
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.setup;
    final selected = widget.templates.where((t) => t.id == s.templateId).firstOrNull;
    final withLink = widget.catalogs.where((c) => c.token != null).toList();
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('Mensaje', style: Theme.of(context).textTheme.titleSmall),
            const SizedBox(height: 6),
            Wrap(
              spacing: 6,
              runSpacing: 4,
              children: [
                for (final t in widget.templates)
                  ChoiceChip(
                    key: Key('mensaje-${t.id}'),
                    label: Text(t.name),
                    selected: t.id == s.templateId,
                    onSelected: (_) =>
                        widget.onChanged(s.copyWith(templateId: t.id, templateName: t.name, text: t.text)),
                  ),
                ChoiceChip(
                  key: const Key('mensaje-escribir'),
                  label: const Text('Escribir uno'),
                  selected: s.templateId == null,
                  onSelected: (_) => widget.onChanged(s.copyWith(clearTemplate: true, text: '')),
                ),
              ],
            ),
            const SizedBox(height: 8),
            TextField(
              key: const Key('texto-mensaje'),
              controller: _text,
              minLines: 2,
              maxLines: 6,
              onChanged: (v) => widget.onChanged(s.copyWith(text: v)),
              decoration: const InputDecoration(
                border: OutlineInputBorder(),
                isDense: true,
                helperText: 'Se completan solos: {nombre} {comercio} {zona} {dia} {cuando} {enlace}',
                helperMaxLines: 2,
              ),
            ),
            Row(
              children: [
                TextButton.icon(
                  key: const Key('guardar-mensaje'),
                  onPressed: _text.text.trim().isEmpty ? null : _save,
                  icon: const Icon(Icons.bookmark_add_outlined, size: 18),
                  label: const Text('Guardar mensaje'),
                ),
                const Spacer(),
                if (selected != null && selected.canDelete)
                  TextButton.icon(
                    onPressed: () => _delete(selected),
                    icon: const Icon(Icons.delete_outline, size: 18),
                    label: const Text('Borrar'),
                  ),
              ],
            ),
            if (widget.showCatalog) ...[
            const Divider(height: 16),
            Text('Catálogo', style: Theme.of(context).textTheme.titleSmall),
            const SizedBox(height: 6),
            SegmentedButton<CatalogChoice>(
              key: const Key('catalogo-elegido'),
              showSelectedIcon: false,
              segments: const [
                ButtonSegment(value: CatalogChoice.own, label: Text('El propio')),
                ButtonSegment(value: CatalogChoice.general, label: Text('General')),
                ButtonSegment(value: CatalogChoice.none, label: Text('Sin catálogo')),
              ],
              selected: {s.choice},
              onSelectionChanged: (v) => widget.onChanged(
                s.copyWith(
                  choice: v.first,
                  general: v.first == CatalogChoice.general && s.general == null && withLink.isNotEmpty
                      ? withLink.first
                      : null,
                ),
              ),
            ),
            const SizedBox(height: 6),
            if (s.choice == CatalogChoice.own)
              Text(
                widget.isAdmin
                    ? 'Cada cliente recibe su catálogo, con "Lo que comprás siempre". Si no tiene, se arma con su lista habitual.'
                    : 'Cada cliente recibe su catálogo, con "Lo que comprás siempre" (los que tienen uno armado).',
                style: Theme.of(context).textTheme.bodySmall,
              )
            else if (s.choice == CatalogChoice.general)
              withLink.isEmpty
                  ? Text(
                      'No hay catálogos generales vigentes para mandar. Creá uno en "Catálogo general".',
                      style: TextStyle(color: Tonos.of(context).etiquetaRoja.$2),
                    )
                  : DropdownButtonFormField<String>(
                      key: const Key('catalogo-general'),
                      initialValue: s.general?.id ?? withLink.first.id,
                      isExpanded: true,
                      decoration: const InputDecoration(border: OutlineInputBorder(), isDense: true),
                      items: [
                        for (final c in withLink) DropdownMenuItem(value: c.id, child: Text(c.name, overflow: TextOverflow.ellipsis)),
                      ],
                      onChanged: (id) => widget.onChanged(s.copyWith(general: withLink.firstWhere((c) => c.id == id))),
                    ),
            ],
          ],
        ),
      ),
    );
  }
}

/// Manda el mensaje a un cliente: arma el enlace, abre WhatsApp con el texto y marca "enviado".
/// Devuelve true si se abrió WhatsApp.
Future<bool> sendContactMessage(
  BuildContext context,
  ContactClient client,
  SendSetup setup, {
  required DateTime today,
  required bool isAdmin,
  ContactApi api = const ContactApi(),
  WhatsAppLauncher launch = launchWhatsAppLink,
}) async {
  final messenger = ScaffoldMessenger.of(context);
  void say(String text) => messenger.showSnackBar(SnackBar(content: Text(text)));
  final phone = client.phone;
  if (phone == null) {
    say('${client.name} no tiene un celular cargado. Agregalo en su ficha.');
    return false;
  }
  if (setup.text.trim().isEmpty) {
    say('Escribí o elegí un mensaje.');
    return false;
  }
  String? link;
  var setupUsed = setup;
  switch (setup.choice) {
    case CatalogChoice.general:
      final token = setup.general?.token;
      if (token == null) {
        say('Elegí un catálogo general.');
        return false;
      }
      link = generalCatalogLink(token);
    case CatalogChoice.own:
      try {
        link = clientCatalogLink(await api.clientToken(client.id));
      } on PostgrestException catch (e) {
        if (!context.mounted) return false;
        final withoutLink = await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            title: Text(client.name),
            content: Text(e.message),
            actions: [
              TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancelar')),
              FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Mandar sin catálogo')),
            ],
          ),
        );
        if (withoutLink != true) return false;
        setupUsed = setup.copyWith(choice: CatalogChoice.none);
      } catch (_) {
        say('Sin señal: no se pudo armar el enlace del catálogo. Probá "Sin catálogo" o más tarde.');
        return false;
      }
    case CatalogChoice.none:
      break;
  }
  final text = renderMessage(setup.text, client, today: today, link: link);
  bool opened;
  try {
    opened = await launch(whatsAppLink(phone, text: text));
  } catch (_) {
    opened = false;
  }
  if (!opened) {
    say('No se pudo abrir WhatsApp.');
    return false;
  }
  try {
    await api.mark(client.id, 'enviado', detail: setupUsed.detail);
  } catch (_) {
    say('Se abrió WhatsApp, pero sin señal no se guardó la marca "enviado".');
  }
  return true;
}

/// Una fila de cliente con lo hecho hoy y el botón para mandarle el mensaje.
class ContactRow extends StatelessWidget {
  const ContactRow({
    super.key,
    required this.client,
    required this.onSend,
    required this.onMark,
    this.showSeller = false,
    this.highlight = false,
  });

  final ContactClient client;
  final VoidCallback onSend;
  final void Function(String state, bool remove) onMark;
  final bool showSeller;

  /// El siguiente de la tanda.
  final bool highlight;

  @override
  Widget build(BuildContext context) {
    final tonos = Tonos.of(context);
    final small = Theme.of(context).textTheme.bodySmall;
    final details = [
      if (client.place.isNotEmpty) client.place,
      lastOrderText(client.lastOrder),
      if (showSeller && client.seller != null) client.seller!,
    ].join(' · ');
    final done = client.done;
    return Container(
      color: highlight ? Theme.of(context).colorScheme.primaryContainer.withValues(alpha: 0.35) : null,
      child: ListTile(
        key: Key('contacto-${client.id}'),
        contentPadding: const EdgeInsets.symmetric(horizontal: 12),
        title: Text(client.name, maxLines: 1, overflow: TextOverflow.ellipsis),
        subtitle: Wrap(
          spacing: 6,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(details, style: small),
            if (seAvisaAntes(client.saleMode))
              _Tag(client.saleMode == 'mixta' ? 'directa + preventa' : 'venta directa', tonos.etiquetaAmarilla),
            if (client.phone == null) _Tag('sin celular', tonos.etiquetaGris),
            if (done.contains('respondio')) _Tag('respondió', tonos.etiquetaVerde),
            if (done.contains('visitado')) _Tag('visitado', tonos.etiquetaVioleta),
          ],
        ),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (done.contains('enviado'))
              Padding(
                padding: const EdgeInsets.only(right: 4),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.check, size: 16, color: tonos.etiquetaVerde.$2),
                    Text(' Enviado', style: TextStyle(color: tonos.etiquetaVerde.$2, fontSize: 13)),
                  ],
                ),
              )
            else
              OutlinedButton.icon(
                key: Key('enviar-${client.id}'),
                onPressed: client.phone == null ? null : onSend,
                icon: const Icon(Icons.chat_outlined, size: 18),
                label: const Text('Enviar'),
              ),
            PopupMenuButton<(String, bool)>(
              key: Key('marcar-${client.id}'),
              tooltip: 'Marcar',
              onSelected: (v) => onMark(v.$1, v.$2),
              itemBuilder: (_) => [
                if (done.contains('enviado')) const PopupMenuItem(value: ('enviado', false), child: Text('Volver a mandar')),
                PopupMenuItem(
                  value: ('respondio', done.contains('respondio')),
                  child: Text(done.contains('respondio') ? 'Quitar "respondió"' : 'Respondió'),
                ),
                PopupMenuItem(
                  value: ('visitado', done.contains('visitado')),
                  child: Text(done.contains('visitado') ? 'Quitar "visitado"' : 'Visitado'),
                ),
                if (done.contains('enviado'))
                  const PopupMenuItem(value: ('enviado', true), child: Text('Quitar "enviado"')),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _Tag extends StatelessWidget {
  const _Tag(this.text, this.colors);
  final String text;
  final (Color, Color) colors;
  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
    decoration: BoxDecoration(color: colors.$1, borderRadius: BorderRadius.circular(6)),
    child: Text(text, style: TextStyle(fontSize: 11, color: colors.$2)),
  );
}

/// El primer mensaje para empezar: "Aviso de visita" (o el primero guardado).
SendSetup initialSetup(List<MessageTemplate> templates) {
  final first = templates.isEmpty ? null : templates.first;
  return SendSetup(templateId: first?.id, templateName: first?.name, text: first?.text ?? '');
}
