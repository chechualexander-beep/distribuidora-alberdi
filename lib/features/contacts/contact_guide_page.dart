import 'package:flutter/material.dart';

import '../../core/app_theme.dart';
import '../../core/desktop_records.dart';

/// Un tema del instructivo de Contactar: los pasos y lo que conviene evitar.
class _Tema {
  const _Tema(this.icon, this.title, this.steps, {this.avoid = const []});
  final IconData icon;
  final String title;
  final List<String> steps;
  final List<String> avoid;
}

/// Temas (el número sirve para abrir el instructivo en el que corresponde).
abstract final class ContactGuide {
  static const today = 0;
  static const message = 1;
  static const saleMode = 2;
  static const group = 3;
  static const campaignBuild = 4;
  static const campaignSend = 5;
  static const problems = 6;
}

const _temas = <_Tema>[
  _Tema(Icons.campaign_outlined, 'Contactar hoy', [
    'Arriba están los clientes que se visitan hoy (según el "Día de visita" de su ficha).',
    'Abajo, "Avisar hoy": los de venta directa (y los de "venta directa y a veces preventa") que se visitan '
        'mañana; el sábado aparecen los del lunes. Conviene mandarles el catálogo un día antes, así preparan el pedido.',
    'Tocá Enviar: se abre WhatsApp con el mensaje escrito. Tocá enviar en WhatsApp y volvé a la app: queda "Enviado".',
    'Con los tres puntitos de cada cliente marcás "Respondió" o "Visitado", o quitás una marca.',
    'Filtros: Todos / Faltan / Hechos. El administrador también puede ver un preventista solo.',
    'En el inicio, "N para contactar" cuenta los que todavía no tienen ninguna marca hoy.',
  ], avoid: [
    'Marcar "Enviado" sin haberlo mandado: al otro día nadie sabe a quién le faltó.',
  ]),
  _Tema(Icons.chat_outlined, 'Mensaje y catálogo', [
    'Tocá "Mensaje y catálogo" para abrirlo. Elegí un mensaje guardado o "Escribir uno"; lo podés cambiar antes de enviar.',
    'Lo que va entre llaves se completa solo: {nombre} (el dueño; si no está cargado, el comercio), {comercio}, {zona}, '
        '{dia} (día de visita), {cuando} (Hoy / Mañana / El martes) y {enlace} (el catálogo).',
    '"Guardar mensaje" lo deja para otro día. El administrador puede compartir los suyos con los preventistas.',
    'Catálogo: "El propio" (cada cliente con sus precios y "Lo que comprás siempre"), "General" (uno de los '
        'catálogos generales vigentes) o "Sin catálogo".',
    'Si un cliente no tiene catálogo propio, al administrador se le arma solo con la lista habitual del cliente; '
        'el preventista puede mandarlo sin catálogo.',
    'El enlace propio que sale desde Contactar dura 36 horas: alcanza para avisar el día anterior.',
  ]),
  _Tema(Icons.local_shipping_outlined, 'Cómo le vendemos (preventa o venta directa)', [
    'En la ficha del cliente → Editar → "Cómo le vendemos": Preventa, Venta directa, o Venta directa y a veces preventa.',
    'Decide quién aparece en "Avisar hoy" (venta directa y los mixtos).',
    'Se llenó solo con lo que cada cliente compró en los últimos 60 días: corregilo cuando no coincida.',
    'Si un cliente no aparece nunca en Contactar: revisá que tenga día de visita cargado. Abajo de la lista dice '
        'cuántos clientes no tienen día de visita.',
  ]),
  _Tema(Icons.groups_outlined, 'Enviar a un grupo', [
    'En Contactar, arriba a la derecha: "A un grupo".',
    'Elegí "Por día de visita" o "Por zona" (podés marcar varios) y, si querés, "Solo los de venta directa".',
    'Elegí mensaje y catálogo y mirá la vista previa ("Así le llega a…").',
    'Tocá "Empezar envío" y después "Enviar al siguiente": se abre WhatsApp con cada uno. Volvé a la app después de cada envío.',
    'Para algo que querés seguir varios días (quién lo abrió, quién pidió) conviene una Campaña.',
  ], avoid: [
    'Mandarle el mismo mensaje dos veces el mismo día: fijate si ya dice "Enviado".',
  ]),
  _Tema(Icons.flag_outlined, 'Campañas: armar una', [
    'Contactar → Campañas → Armar campaña. Las arman el administrador y los preventistas habilitados para catálogos generales.',
    'Nombre (solo para reconocerla; el cliente no lo ve).',
    'Catálogo general: elegí uno que tengas o "Crear un catálogo nuevo" (por ejemplo, con las ofertas de la semana).',
    'Mensaje: uno guardado o escrito. Si no tiene {enlace}, el enlace se pone al final.',
    'Clientes: elegí arriba Todos / Preventa / Venta directa y agregá con las ayudas: Día de visita, Zona, '
        'Localidad, "No compran hace…" o "Buscar uno". Quitá con la X el que no va.',
    'Si dice "ya está en otra campaña", pensá si conviene que reciba las dos.',
    'Tocá "Guardar y empezar a enviar".',
  ]),
  _Tema(Icons.insights_outlined, 'Campañas: enviar y seguir', [
    '"Enviar al siguiente" manda a cada uno, en orden. Se puede seguir otro día o desde la PC: la app recuerda a quién ya se mandó.',
    'Cada envío cuenta como contacto del día: en Contactar aparece "Enviado".',
    '"Lo abrió": el cliente abrió el catálogo desde su enlace (cuántas veces y cuándo). Deslizá hacia abajo para actualizar.',
    '"Pidió": tiene un pedido cargado en la app mientras duró la campaña. Los pedidos del catálogo general llegan '
        'por WhatsApp: cargalos para que cuenten.',
    'Dura lo mismo que el catálogo general (7 días). En el menú de arriba: Cambiar clientes o mensaje, Repetir con '
        'otro catálogo (para la semana siguiente), Terminar y Borrar.',
    'Idea: a los que lo abrieron y no pidieron, llamalos o visitalos primero.',
  ]),
  _Tema(Icons.help_outline, 'Si algo no anda', [
    '"No se pudo abrir WhatsApp": revisá que esté instalado. En la PC, WhatsApp de escritorio (o WhatsApp Web abierto en el navegador).',
    '"Sin celular": cargalo en la ficha del cliente (código de área y número).',
    'El cliente dice que el enlace venció: el propio dura 36 horas, mandalo de nuevo. El general dura 7 días: creá otro o repetí la campaña.',
    'No aparece "Campañas": hace falta el permiso de catálogos generales (lo habilita el administrador).',
    'Sin señal: la lista se ve con lo guardado, pero las marcas y los envíos no se guardan hasta que vuelve la señal.',
    '"Lo abrió" no cambia: deslizá hacia abajo para actualizar. Si sigue igual, quizás abrió un enlace viejo o el de otra persona.',
    'Un cliente aparece en "Avisar hoy" y no debería: cambiá "Cómo le vendemos" en su ficha.',
  ]),
];

/// Instructivo de Contactar, grupos y campañas. [open]: el tema que se muestra abierto.
class ContactGuidePage extends StatelessWidget {
  const ContactGuidePage({super.key, this.open});
  final int? open;

  @override
  Widget build(BuildContext context) {
    final t = Tonos.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('Cómo usar Contactar')),
      body: DesktopForm(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(12, 12, 12, 24),
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 0, 4, 10),
              child: Text(
                'La idea: que ningún cliente (ni ninguna zona) se quede sin su mensaje o su catálogo. '
                'La app dice a quién le toca hoy, arma el mensaje y recuerda a quién ya se le mandó.',
                style: TextStyle(fontSize: 15, color: t.filaTexto),
              ),
            ),
            for (final (i, tema) in _temas.indexed)
              Card(
                margin: const EdgeInsets.only(bottom: 8),
                child: ExpansionTile(
                  key: PageStorageKey('guia-contactar-$i'),
                  initiallyExpanded: i == open,
                  leading: Icon(tema.icon),
                  title: Text(tema.title, style: const TextStyle(fontWeight: FontWeight.bold)),
                  childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                  expandedCrossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    for (final (n, paso) in tema.steps.indexed)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 6),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            SizedBox(
                              width: 22,
                              child: Text('${n + 1}.', style: const TextStyle(fontWeight: FontWeight.bold)),
                            ),
                            Expanded(child: Text(paso)),
                          ],
                        ),
                      ),
                    for (final evitar in tema.avoid)
                      Container(
                        margin: const EdgeInsets.only(top: 4),
                        padding: const EdgeInsets.all(8),
                        decoration: BoxDecoration(
                          color: t.oscuro ? const Color(0xFF501313) : const Color(0xFFFCEBEB),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Icon(Icons.block, size: 18, color: t.rojo),
                            const SizedBox(width: 6),
                            Expanded(child: Text('Evitá: $evitar', style: TextStyle(color: t.rojo))),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// Botón "?" de la barra de arriba que abre el instructivo en el tema que corresponde.
class ContactHelpButton extends StatelessWidget {
  const ContactHelpButton({super.key, required this.topic});
  final int topic;

  @override
  Widget build(BuildContext context) => IconButton(
    key: const Key('ayuda-contactar'),
    tooltip: 'Cómo usar Contactar',
    icon: const Icon(Icons.help_outline),
    onPressed: () => Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => ContactGuidePage(open: topic)),
    ),
  );
}

/// Texto de la barra de arriba en dorado (con la letra del tema la barra negra lo escondía).
ButtonStyle get appBarTextStyle => TextButton.styleFrom(foregroundColor: AppColors.dorado);
