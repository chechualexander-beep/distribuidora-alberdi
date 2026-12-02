import 'package:distribuidora_alberdi/features/orders/order_share_text.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final detalles = [
    {
      'cantidad': 10, 'cantidad_entregada': 10, 'precio_unitario': 1500, 'subtotal': 15000,
      'agregado_en_entrega': false, 'productos': {'nombre': 'Gaseosa'},
    },
    // Agregado en la entrega: cantidad y subtotal en 0 (no está en la factura).
    {
      'cantidad': 0, 'cantidad_entregada': 2, 'precio_unitario': 1500, 'subtotal': 0,
      'agregado_en_entrega': true, 'productos': {'nombre': 'Gaseosa'},
    },
  ];

  test('entregado: los agregados salen con su importe y suman al total', () {
    final texto = orderShareText(
      clientName: 'Kiosco', operation: 'pedido', details: detalles, orderTotal: 15000, delivered: true,
    );
    expect(texto, contains('10 x Gaseosa - \$15.000'));
    expect(texto, contains('2 x Gaseosa (agregado) - \$3.000'));
    expect(texto, contains('TOTAL: \$18.000'));
    expect(texto, isNot(contains('\$0')));
  });

  test('sin entregar: lo pedido y el total del pedido', () {
    final texto = orderShareText(
      clientName: 'Kiosco', operation: 'venta_directa', details: detalles.take(1).toList(), orderTotal: 15000,
      delivered: false, observation: 'Tocar timbre',
    );
    expect(texto, contains('VENTA DIRECTA'));
    expect(texto, contains('10 x Gaseosa - \$15.000'));
    expect(texto, contains('TOTAL: \$15.000'));
    expect(texto, contains('Observación: Tocar timbre'));
  });
}
