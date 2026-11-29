import '../../core/desktop_records.dart';
import 'package:distribuidora_alberdi/core/app_theme.dart';
import '../../core/desktop_table.dart';
import '../../core/whatsapp_link.dart';
import 'package:flutter/material.dart';

import 'edit_client_page.dart';
import '../orders/new_order_page.dart';
import 'client_catalog_page.dart';
import 'credit_account_page.dart';
import '../balances/balance_repository.dart';
import '../balances/balances_page.dart';
import '../balances/client_payment_dialog.dart';
import 'client_filters.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:share_plus/share_plus.dart';
import '../../core/offline_queries.dart';
import '../../core/pending_orders.dart';
import 'package:distribuidora_alberdi/core/money_format.dart';

class ClientDetailPage extends StatefulWidget {
  final Map<String, dynamic> cliente;

  final SupabaseClient? client;
  final bool soloConsulta;

  const ClientDetailPage({
    super.key,
    required this.cliente,
    this.client,
    this.soloConsulta = false,
  });

  @override
  State<ClientDetailPage> createState() => _ClientDetailPageState();
}

class _ClientDetailPageState extends State<ClientDetailPage> {
  SupabaseClient get _client => widget.client ?? Supabase.instance.client;
  bool _puedeCrearPedido = false;
  bool _cargandoCompras = true;
  String? _errorCompras;
  List<Map<String, dynamic>> _pedidosPendientes = [];
  List<Map<String, dynamic>> _historialPagos = [];
  List<Map<String, dynamic>> _ultimasCompras = [];
  bool _cargandoSaldo = true;
  bool _esAdministrador = false;
  String? _errorSaldo;
  String? _errorHistorial;

  double _totalCompras = 0;
  double _totalPagado = 0;
  double _saldoPendiente = 0;
  /// Cliente nuevo hecho sin señal que todavía está solo en el teléfono: no tiene compras
  /// ni cobros, y no se puede editar ni cobrar hasta que llegue al servidor.
  bool get _sinEnviar =>
      PendingOrders.instance.isPendingClient(widget.cliente['id']?.toString());

  @override
  void initState() {
    super.initState();
    if (_sinEnviar) {
      _cargandoCompras = false;
    } else {
      _cargarUltimasCompras();
      _cargarHistorialPagos();
    }
    _cargarSaldoPendiente();
    if (!widget.soloConsulta) _cargarRolUsuario();
  }

  @override
  void dispose() {
    super.dispose();
  }

  Future<void> _cargarRolUsuario() async {
    final usuarioId = _client.auth.currentUser?.id;

    if (usuarioId == null) return;

    try {
      final usuario = await consultarRolActivo(_client, usuarioId);

      if (!mounted) return;

      setState(() {
        _esAdministrador = usuario['rol'] == 'administrador';
        _puedeCrearPedido =
            usuario['activo'] == true &&
            widget.cliente['activo'] == true &&
            (_esAdministrador ||
                (usuario['rol'] == 'preventista' &&
                    widget.cliente['preventista_id'] == usuarioId));
      });
    } catch (_) {
      if (!mounted) return;

      setState(() {
        _esAdministrador = false;
      });
    }
  }

  Future<void> _cargarSaldoPendiente() async {
    try {
      final clienteId = widget.cliente['id']?.toString();

      if (clienteId == null || clienteId.isEmpty) {
        throw Exception('Cliente sin ID');
      }

      final saldoCentral = await consultarSaldoDetalle(_client, clienteId);
      final saldos = await consultarPedidosConSaldo(_client, clienteId);
      final pedidosPendientes = saldos
          .map(
            (s) => <String, dynamic>{
              'id': s['pedido_id'],
              'created_at': s['created_at'],
              'total': s['total_neto'],
              'pagado': s['total_pagado'],
              'saldo': s['saldo_pendiente'],
            },
          )
          .toList();
      if (!mounted) return;

      setState(() {
        _totalCompras =
            double.tryParse(saldoCentral?['total_neto']?.toString() ?? '') ?? 0;

        _totalPagado =
            double.tryParse(saldoCentral?['total_pagado']?.toString() ?? '') ??
            0;

        _saldoPendiente =
            double.tryParse(
              saldoCentral?['saldo_pendiente']?.toString() ?? '',
            ) ??
            0;

        _pedidosPendientes = pedidosPendientes;
        _cargandoSaldo = false;
      });
    } catch (_) {
      if (!mounted) return;

      setState(() {
        _errorSaldo = 'No se pudo calcular el saldo pendiente.';
        _cargandoSaldo = false;
      });
    }
  }

  Future<void> _cargarHistorialPagos() async {
    try {
      final clienteId = widget.cliente['id']?.toString();

      if (clienteId == null || clienteId.isEmpty) {
        throw Exception('Cliente sin ID');
      }

      final respuesta = await _client
          .from('cobros_cliente')
          .select('''
          id,
          importe,
          medio_pago,
          fecha_pago,
          observacion
        ''')
          .eq('cliente_id', clienteId)
          .order('fecha_pago', ascending: false);

      if (!mounted) return;

      setState(() {
        _historialPagos = List<Map<String, dynamic>>.from(respuesta);
        _errorHistorial = null;
      });
    } catch (_) {
      if (mounted) {
        setState(
          () => _errorHistorial = 'No se pudo cargar el historial de cobros.',
        );
      }
    }
  }

  Future<void> _cargarUltimasCompras() async {
    try {
      final clienteId = widget.cliente['id']?.toString();

      if (clienteId == null || clienteId.isEmpty) {
        throw Exception('Cliente sin ID');
      }

      final respuesta = await _client
          .from('pedidos')
          .select('''
              id,
              created_at,
              total,
              estado,
              pedido_detalles (
                cantidad,
                precio_unitario,
                subtotal,
                tipo_precio,
                productos (
                  nombre,
                  codigo
                )
              )
              ''')
          .eq('cliente_id', clienteId)
          .order('created_at', ascending: false)
          .limit(2);

      if (!mounted) return;

      setState(() {
        _ultimasCompras = List<Map<String, dynamic>>.from(respuesta);
        _cargandoCompras = false;
      });
    } catch (_) {
      if (!mounted) return;

      setState(() {
        _errorCompras = 'No se pudieron cargar las últimas compras.';
        _cargandoCompras = false;
      });
    }
  }

  String _texto(dynamic valor) {
    if (valor == null) return 'Sin información';

    final texto = valor.toString().trim();

    return texto.isEmpty ? 'Sin información' : texto;
  }

  Future<void> _abrirEnMapa() async {
    final latitud = widget.cliente['latitud'];
    final longitud = widget.cliente['longitud'];

    if (latitud == null || longitud == null) {
      return;
    }

    final uri = Uri.parse(
      'https://www.google.com/maps/search/?api=1&query=$latitud,$longitud',
    );

    final abierto = await launchUrl(uri, mode: LaunchMode.externalApplication);

    if (!abierto && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('No se pudo abrir el mapa.')),
      );
    }
  }

  Future<void> _compartirUbicacion() async {
    final latitud = widget.cliente['latitud'];
    final longitud = widget.cliente['longitud'];

    if (latitud == null || longitud == null) {
      if (!mounted) return;

      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Este cliente no tiene una ubicación guardada.'),
        ),
      );
      return;
    }

    final nombre = widget.cliente['nombre_comercio']?.toString() ?? 'Cliente';

    final texto =
        '''
Ubicación de $nombre

https://www.google.com/maps/search/?api=1&query=$latitud,$longitud
''';

    await SharePlus.instance.share(ShareParams(text: texto));
  }

  String _formatearFechaUbicacion() {
    final valor = widget.cliente['ubicacion_actualizada_at'];

    if (valor == null) {
      return 'Sin fecha de actualización';
    }

    final fecha = DateTime.tryParse(valor.toString());

    if (fecha == null) {
      return 'Sin fecha de actualización';
    }

    final fechaLocal = fecha.toLocal();

    final dia = fechaLocal.day.toString().padLeft(2, '0');
    final mes = fechaLocal.month.toString().padLeft(2, '0');
    final anio = fechaLocal.year.toString();

    final hora = fechaLocal.hour.toString().padLeft(2, '0');
    final minuto = fechaLocal.minute.toString().padLeft(2, '0');

    return '$dia/$mes/$anio $hora:$minuto';
  }

  @override
  Widget build(BuildContext context) {
    final comercio = _texto(widget.cliente['nombre_comercio']);
    final whatsapp = normalizeArgentineWhatsApp(
      widget.cliente['telefono']?.toString(),
    );

    return Scaffold(
      appBar: AppBar(title: const Text('Ficha del cliente')),
      body: DesktopForm(
        child: ListView(
          padding: const EdgeInsets.all(20),
          children: [
            const CircleAvatar(
              radius: 42,
              child: Icon(Icons.storefront, size: 42),
            ),
            const SizedBox(height: 18),
            Text(
              comercio,
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 26, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 16),
            if (_puedeCrearPedido && !widget.soloConsulta)
              Align(
                child: OutlinedButton.icon(
                  icon: const Icon(Icons.add),
                  label: const Text('Nuevo pedido'),
                  onPressed: () => Navigator.of(context).push<void>(
                    MaterialPageRoute(
                      builder: (_) => NewOrderPage(
                        clienteId: widget.cliente['id'] as String,
                        client: _client,
                      ),
                    ),
                  ),
                ),
              ),
            if (_sinEnviar)
              Card(
                color: Tonos.of(context).avisoFondo,
                child: const ListTile(
                  leading: Icon(Icons.cloud_upload_outlined, color: AppColors.naranja),
                  title: Text('Guardado en el teléfono'),
                  subtitle: Text(
                    'Cliente nuevo hecho sin señal: se envía solo cuando vuelva la conexión. '
                    'Ya le podés hacer pedidos; editarlo y cobrarle, cuando se envíe.',
                  ),
                ),
              ),
            if (_esAdministrador && !_sinEnviar)
              OutlinedButton.icon(
                icon: const Icon(Icons.account_balance_wallet_outlined),
                label: const Text('Ver saldo / Registrar pago'),
                onPressed: () async {
                  await Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (_) => ClientBalancePage(
                        clientId: widget.cliente['id'].toString(),
                      ),
                    ),
                  );
                  if (mounted) {
                    await _cargarSaldoPendiente();
                    await _cargarHistorialPagos();
                  }
                },
              ),
            if (_esAdministrador && !_sinEnviar)
              OutlinedButton.icon(
                icon: const Icon(Icons.shopping_bag_outlined),
                label: const Text('Catálogo web del cliente'),
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (_) => ClientCatalogPage(cliente: widget.cliente),
                  ),
                ),
              ),
            if (!widget.soloConsulta && !_sinEnviar)
              OutlinedButton.icon(
                icon: const Icon(Icons.account_balance_wallet_outlined),
                label: const Text('Créditos y reintegros'),
                onPressed: () async {
                  await Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (_) => CreditAccountPage(
                        clienteId: widget.cliente['id'].toString(),
                        esAdministrador: _esAdministrador,
                      ),
                    ),
                  );
                  if (mounted) await _cargarSaldoPendiente();
                },
              ),
            const SizedBox(height: 30),

            _DatoCliente(
              icono: Icons.location_on_outlined,
              titulo: 'Dirección',
              valor: _texto(widget.cliente['direccion']),
            ),

            _DatoCliente(
              icono: Icons.location_city_outlined,
              titulo: 'Localidad',
              valor: _texto(widget.cliente['localidad']),
            ),

            _DatoCliente(
              icono: Icons.person_outline,
              titulo: 'Propietario',
              valor: _texto(widget.cliente['propietario']),
            ),

            _DatoCliente(
              icono: Icons.phone_outlined,
              titulo: 'Teléfono',
              valor: _texto(widget.cliente['telefono']),
            ),
            if (whatsapp != null)
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton(
                  onPressed: () => openWhatsApp(context, whatsapp),
                  child: const Text('Abrir WhatsApp'),
                ),
              ),

            _DatoCliente(
              icono: Icons.map_outlined,
              titulo: 'Zona',
              valor: _texto(widget.cliente['zona']),
            ),

            _DatoCliente(
              icono: Icons.event_repeat,
              titulo: 'Día de visita',
              valor: nombreDiaVisita(diaVisitaCliente(widget.cliente)),
            ),
            if (widget.cliente.containsKey('modo_venta'))
              _DatoCliente(
                icono: Icons.local_shipping_outlined,
                titulo: 'Cómo le vendemos',
                valor: modosVenta[modoVentaCliente(widget.cliente)]!,
              ),
            _DatoCliente(
              icono: Icons.notes_outlined,
              titulo: 'Observaciones',
              valor: _texto(widget.cliente['observaciones']),
            ),
            Card(
              margin: const EdgeInsets.only(bottom: 10),
              child: ListTile(
                leading: const Icon(Icons.price_change_outlined),
                title: const Text(
                  'Lista de precios habitual',
                  style: TextStyle(fontWeight: FontWeight.w600),
                ),
                subtitle: Text(switch (widget.cliente['tipo_precio_habitual']
                    ?.toString()) {
                  'promo' => 'Promo',
                  'interior' => 'Interior',
                  'normal' => 'Normal',
                  _ => 'Sin preferencia',
                }),
                trailing: widget.soloConsulta
                    ? null
                    : const Icon(Icons.chevron_right),
                onTap: widget.soloConsulta
                    ? null
                    : () async {
                        final seleccion = await showModalBottomSheet<String>(
                          context: context,
                          builder: (context) {
                            return SafeArea(
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  const ListTile(
                                    title: Text(
                                      'Lista de precios habitual',
                                      style: TextStyle(
                                        fontWeight: FontWeight.bold,
                                      ),
                                    ),
                                  ),
                                  ListTile(
                                    title: const Text('Normal'),
                                    onTap: () =>
                                        Navigator.pop(context, 'normal'),
                                  ),
                                  ListTile(
                                    title: const Text('Promo'),
                                    onTap: () =>
                                        Navigator.pop(context, 'promo'),
                                  ),
                                  ListTile(
                                    title: const Text('Interior'),
                                    onTap: () =>
                                        Navigator.pop(context, 'interior'),
                                  ),
                                  ListTile(
                                    title: const Text('Sin preferencia'),
                                    onTap: () => Navigator.pop(context, ''),
                                  ),
                                ],
                              ),
                            );
                          },
                        );

                        if (seleccion == null) return;
                        try {
                          await _client
                              .from('clientes')
                              .update({
                                'tipo_precio_habitual': seleccion.isEmpty
                                    ? null
                                    : seleccion,
                              })
                              .eq('id', widget.cliente['id']);

                          if (!mounted) return;

                          setState(() {
                            widget.cliente['tipo_precio_habitual'] =
                                seleccion.isEmpty ? null : seleccion;
                          });

                          ScaffoldMessenger.of(this.context).showSnackBar(
                            const SnackBar(
                              content: Text('Lista habitual actualizada'),
                            ),
                          );
                        } catch (_) {
                          if (!mounted) return;

                          ScaffoldMessenger.of(this.context).showSnackBar(
                            const SnackBar(
                              content: Text(
                                'No se pudo actualizar la lista habitual',
                              ),
                            ),
                          );
                        }
                      },
              ),
            ),
            const SizedBox(height: 24),
            if (widget.cliente['latitud'] != null &&
                widget.cliente['longitud'] != null) ...[
              Card(
                margin: const EdgeInsets.only(bottom: 10),
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Row(
                        children: [
                          Icon(Icons.location_on_outlined),
                          SizedBox(width: 10),
                          Text(
                            'Ubicación del cliente',
                            style: TextStyle(
                              fontWeight: FontWeight.w600,
                              fontSize: 16,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      const Text('Ubicación guardada'),
                      const SizedBox(height: 4),
                      Text(
                        'Actualizada: ${_formatearFechaUbicacion()}',
                        style: const TextStyle(
                          fontSize: 13,
                          color: AppColors.gris,
                        ),
                      ),
                      const SizedBox(height: 12),
                      SizedBox(
                        width: double.infinity,
                        child: OutlinedButton.icon(
                          onPressed: _abrirEnMapa,
                          icon: const Icon(Icons.map_outlined),
                          label: const Text('ABRIR EN MAPA'),
                        ),
                      ),
                      const SizedBox(height: 8),

                      SizedBox(
                        width: double.infinity,
                        child: OutlinedButton.icon(
                          onPressed: _compartirUbicacion,
                          icon: const Icon(Icons.share_outlined),
                          label: const Text('COMPARTIR UBICACIÓN'),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 14),
            ],

            if (_cargandoSaldo)
              const Center(
                child: Padding(
                  padding: EdgeInsets.symmetric(vertical: 16),
                  child: CircularProgressIndicator(),
                ),
              )
            else if (_errorSaldo != null)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 12),
                child: Text(
                  _errorSaldo!,
                  style: const TextStyle(color: AppColors.rojo),
                ),
              )
            else
              Card(
                color: _saldoPendiente > 0
                    ? AppColors.naranja.withValues(alpha: 0.12)
                    : AppColors.verde.withValues(alpha: 0.12),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                  side: BorderSide(
                    color: _saldoPendiente > 0 ? AppColors.naranja : AppColors.verde,
                    width: 1.5,
                  ),
                ),
                margin: const EdgeInsets.only(bottom: 20),
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Icon(
                            _saldoPendiente > 0
                                ? Icons.warning_amber_rounded
                                : Icons.check_circle_outline,
                            color: _saldoPendiente > 0
                                ? AppColors.naranja
                                : AppColors.verde,
                          ),
                          const SizedBox(width: 8),
                          Text(
                            _saldoPendiente > 0
                                ? 'Saldo pendiente'
                                : 'Sin saldos pendientes',
                            style: TextStyle(
                              fontSize: 18,
                              fontWeight: FontWeight.bold,
                              color: _saldoPendiente > 0
                                  ? AppColors.naranja
                                  : AppColors.verde,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      if (_pedidosPendientes.isNotEmpty)
                        Text(
                          '${_pedidosPendientes.length} ${_pedidosPendientes.length == 1 ? 'pedido con saldo pendiente' : 'pedidos con saldo pendiente'}',
                          style: const TextStyle(fontWeight: FontWeight.w600),
                        ),
                      Text(
                        'Total vendido: ${formatoPesos(_totalCompras)}',
                      ),
                      Text(
                        'Total pagado: ${formatoPesos(_totalPagado)}',
                      ),
                      if (_saldoPendiente > 0)
                        Text(
                          'Deuda total: ${formatoPesos(_saldoPendiente)}',
                          style: const TextStyle(fontWeight: FontWeight.bold),
                        ),
                      if (_saldoPendiente > 0) ...[
                        if (_pedidosPendientes.isNotEmpty) ...[
                          const SizedBox(height: 12),

                          ..._pedidosPendientes.asMap().entries.map((entry) {
                            final pedido = entry.value;
                            final createdAt = DateTime.tryParse(
                              pedido['created_at']?.toString() ?? '',
                            );

                            final fechaPedido = createdAt == null
                                ? 'Sin fecha'
                                : '${createdAt.day.toString().padLeft(2, '0')}/'
                                      '${createdAt.month.toString().padLeft(2, '0')}/'
                                      '${createdAt.year}';

                            final total =
                                double.tryParse(pedido['total'].toString()) ??
                                0;
                            final pagado =
                                double.tryParse(pedido['pagado'].toString()) ??
                                0;
                            final saldo =
                                double.tryParse(pedido['saldo'].toString()) ??
                                0;

                            return Padding(
                              padding: const EdgeInsets.only(bottom: 6),
                              child: Text(
                                'Pedido $fechaPedido — Total ${formatoPesos(total)} — '
                                'Pagado ${formatoPesos(pagado)} — '
                                'Saldo ${formatoPesos(saldo)}',
                              ),
                            );
                          }),
                        ],
                        const SizedBox(height: 16),
                        if (_esAdministrador && !_sinEnviar)
                          SizedBox(
                            width: double.infinity,
                            child: FilledButton.icon(
                              onPressed: () => showClientPayment(
                                context,
                                BalanceRepository(_client),
                                widget.cliente['id'].toString(),
                                comercio,
                                () async {
                                  await _cargarSaldoPendiente();
                                  await _cargarHistorialPagos();
                                  if (_errorSaldo != null ||
                                      _errorHistorial != null) {
                                    throw StateError(
                                      'Falta actualizar el saldo.',
                                    );
                                  }
                                },
                              ),
                              icon: const Icon(Icons.payments_outlined),
                              label: const Text('REGISTRAR PAGO'),
                            ),
                          ),
                      ],
                    ],
                  ),
                ),
              ),

            if (_errorHistorial != null) Text(_errorHistorial!),
            if (_historialPagos.isNotEmpty) ...[
              const SizedBox(height: 20),

              const Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  'Historial de pagos',
                  style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold),
                ),
              ),

              const SizedBox(height: 12),

              if (useDesktopLayout(context))
                DesktopRecords(
                  embedded: true,
                  records: _historialPagos,
                  fields: [
                    DesktopField(
                      'Fecha',
                      (r) => desktopDate(r['fecha_pago']),
                      width: 220,
                    ),
                    DesktopField(
                      'Importe',
                      (r) => desktopMoney(r['importe']),
                      numeric: true,
                      width: 120,
                    ),
                    DesktopField('Medio', (r) => r['medio_pago']),
                    DesktopField(
                      'Observación',
                      (r) => r['observacion'],
                      width: 280,
                    ),
                  ],
                )
              else
                ..._historialPagos.map((pago) {
                  final fechaUtc = DateTime.tryParse(
                    pago['fecha_pago']?.toString() ?? '',
                  );

                  final fecha = fechaUtc?.toUtc().subtract(
                    const Duration(hours: 3),
                  );

                  final fechaTexto = fecha == null
                      ? 'Fecha sin información'
                      : '${fecha.day.toString().padLeft(2, '0')}/'
                            '${fecha.month.toString().padLeft(2, '0')}/'
                            '${fecha.year}';

                  final importe =
                      double.tryParse(pago['importe']?.toString() ?? '') ?? 0;

                  final medio =
                      pago['medio_pago']?.toString() ?? 'Sin información';

                  final observacion =
                      pago['observacion']?.toString().trim() ?? '';

                  final pedidoData = pago['pedidos'];

                  final fechaPedido = DateTime.tryParse(
                    pedidoData?['created_at']?.toString() ?? '',
                  )?.toLocal();

                  final fechaPedidoTexto = fechaPedido == null
                      ? 'Pedido sin fecha'
                      : 'Pedido del '
                            '${fechaPedido.day.toString().padLeft(2, '0')}/'
                            '${fechaPedido.month.toString().padLeft(2, '0')}/'
                            '${fechaPedido.year}';
                  return Card(
                    margin: const EdgeInsets.only(bottom: 10),
                    child: ListTile(
                      leading: const Icon(Icons.payments_outlined),
                      title: Text(
                        '$fechaTexto — ${formatoPesos(importe)}',
                      ),
                      subtitle: Text(
                        observacion.isEmpty
                            ? 'Medio de pago: $medio\n$fechaPedidoTexto'
                            : 'Medio de pago: $medio\n'
                                  '$fechaPedidoTexto\n'
                                  '$observacion',
                      ),
                    ),
                  );
                }),
            ],
            const SizedBox(height: 8),

            const Align(
              alignment: Alignment.centerLeft,
              child: Text(
                'Últimas compras',
                style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold),
              ),
            ),

            const SizedBox(height: 12),

            if (_cargandoCompras)
              const Center(
                child: Padding(
                  padding: EdgeInsets.symmetric(vertical: 20),
                  child: CircularProgressIndicator(),
                ),
              )
            else if (_errorCompras != null)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 12),
                child: Text(
                  _errorCompras!,
                  style: const TextStyle(color: AppColors.rojo),
                ),
              )
            else if (_ultimasCompras.isEmpty)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 12),
                child: Text(
                  'Este cliente todavía no tiene compras registradas.',
                ),
              )
            else if (useDesktopLayout(context))
              DesktopRecords(
                embedded: true,
                records: _ultimasCompras
                    .expand(
                      (p) => (p['pedido_detalles'] as List? ?? []).map(
                        (d) => <String, dynamic>{
                          ...d as Map<String, dynamic>,
                          'fecha': p['created_at'],
                        },
                      ),
                    )
                    .toList(),
                fields: [
                  DesktopField(
                    'Fecha',
                    (r) => desktopDate(r['fecha']),
                    width: 110,
                  ),
                  DesktopField(
                    'Producto',
                    (r) => (r['productos'] as Map?)?['nombre'],
                    width: 260,
                  ),
                  DesktopField(
                    'Cantidad',
                    (r) => r['cantidad'],
                    numeric: true,
                    width: 90,
                  ),
                  DesktopField(
                    'Precio',
                    (r) => desktopMoney(r['precio_unitario']),
                    numeric: true,
                    width: 120,
                  ),
                  DesktopField('Lista', (r) => r['tipo_precio'], width: 100),
                ],
              )
            else
              ..._ultimasCompras.map((pedido) {
                final fecha = DateTime.tryParse(
                  pedido['created_at']?.toString() ?? '',
                );

                final fechaTexto = fecha == null
                    ? 'Fecha sin información'
                    : '${fecha.day.toString().padLeft(2, '0')}/'
                          '${fecha.month.toString().padLeft(2, '0')}/'
                          '${fecha.year}';

                final detalles =
                    (pedido['pedido_detalles'] as List<dynamic>? ?? [])
                        .cast<Map<String, dynamic>>();

                return Card(
                  margin: const EdgeInsets.only(bottom: 12),
                  child: Padding(
                    padding: const EdgeInsets.all(14),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            const Icon(Icons.receipt_long_outlined),
                            const SizedBox(width: 8),
                            Text(
                              fechaTexto,
                              style: const TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),

                        ...detalles.map((detalle) {
                          final producto =
                              detalle['productos'] as Map<String, dynamic>?;

                          final nombreProducto =
                              producto?['nombre']?.toString() ?? 'Producto';

                          final cantidad =
                              detalle['cantidad']?.toString() ?? '0';

                          final precio =
                              detalle['precio_unitario']?.toString() ?? '0';

                          final tipoPrecio =
                              detalle['tipo_precio']?.toString() ?? 'normal';

                          String nombreTipoPrecio;

                          switch (tipoPrecio) {
                            case 'promo':
                              nombreTipoPrecio = 'Promo';
                              break;
                            case 'interior':
                              nombreTipoPrecio = 'Interior';
                              break;
                            default:
                              nombreTipoPrecio = 'Normal';
                          }

                          return Padding(
                            padding: const EdgeInsets.only(bottom: 10),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  nombreProducto,
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                                const SizedBox(height: 3),
                                Text('Cantidad: $cantidad'),
                                Text('Precio utilizado: ${formatoPesos(precio)}'),
                                Text('Lista: $nombreTipoPrecio'),
                              ],
                            ),
                          );
                        }),
                      ],
                    ),
                  ),
                );
              }),
            const SizedBox(height: 28),

            if (!widget.soloConsulta && !_sinEnviar)
              SizedBox(
                height: 52,
                child: FilledButton.icon(
                  onPressed: () async {
                    final actualizado = await Navigator.of(context).push<bool>(
                      MaterialPageRoute(
                        builder: (_) => EditClientPage(cliente: widget.cliente),
                      ),
                    );

                    if (actualizado == true && context.mounted) {
                      Navigator.of(context).pop(true);
                    }
                  },
                  icon: const Icon(Icons.edit_outlined),
                  label: const Text('EDITAR CLIENTE'),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _DatoCliente extends StatelessWidget {
  final IconData icono;
  final String titulo;
  final String valor;

  const _DatoCliente({
    required this.icono,
    required this.titulo,
    required this.valor,
  });

  @override
  Widget build(BuildContext context) {
    if (useDesktopLayout(context)) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 12),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(icono, size: 20),
            const SizedBox(width: 12),
            SizedBox(
              width: 135,
              child: Text(
                titulo,
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
            ),
            Expanded(child: SelectableText(valor)),
          ],
        ),
      );
    }
    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      child: ListTile(
        leading: Icon(icono),
        title: Text(
          titulo,
          style: const TextStyle(fontWeight: FontWeight.w600),
        ),
        subtitle: Text(valor),
      ),
    );
  }
}
