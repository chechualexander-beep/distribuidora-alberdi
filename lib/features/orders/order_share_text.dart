import '../../core/money_format.dart';

/// Texto del pedido para compartir (WhatsApp). Ya entregado, muestra lo que se entregó (con los productos
/// agregados en la entrega a su precio); antes de entregar, lo pedido.
String orderShareText({
  required String clientName,
  required String operation,
  required List<Map<String, dynamic>> details,
  required double orderTotal,
  required bool delivered,
  String? observation,
}) {
  double n(Object? v) => double.tryParse(v?.toString() ?? '') ?? 0;
  String qty(double v) => v % 1 == 0 ? v.toInt().toString() : v.toString();
  final buffer = StringBuffer()
    ..writeln('DISTRIBUIDORA ALBERDI')
    ..writeln()
    ..writeln('Cliente: $clientName')
    ..writeln()
    ..writeln(operation == 'venta_directa' ? 'VENTA DIRECTA' : 'PEDIDO')
    ..writeln();
  var total = 0.0;
  for (final d in details) {
    final product = d['productos'] as Map<String, dynamic>?;
    final name = product?['nombre']?.toString() ?? 'Producto';
    final added = d['agregado_en_entrega'] == true;
    final quantity = delivered ? n(d['cantidad_entregada']) : n(d['cantidad']);
    if (delivered && quantity == 0) continue;
    // Lo agregado en la entrega no tiene subtotal facturado: va cantidad × precio.
    final amount = delivered || added || n(d['subtotal']) == 0
        ? quantity * n(d['precio_unitario'])
        : n(d['subtotal']);
    total += amount;
    buffer.writeln('${qty(quantity)} x $name${added ? ' (agregado)' : ''} - ${formatoPesos(amount)}');
  }
  buffer
    ..writeln()
    ..writeln('TOTAL: ${formatoPesos(delivered ? total : (orderTotal > 0 ? orderTotal : total))}');
  final note = observation?.trim() ?? '';
  if (note.isNotEmpty) {
    buffer
      ..writeln()
      ..writeln('Observación: $note');
  }
  buffer
    ..writeln()
    ..writeln('Gracias por su compra.');
  return buffer.toString();
}
