import 'package:flutter/material.dart';
import 'client_filters.dart';

class VisitDayField extends StatelessWidget {
  const VisitDayField({
    super.key,
    required this.value,
    required this.onChanged,
  });
  final int? value;
  final ValueChanged<int?>? onChanged;

  @override
  Widget build(BuildContext context) => DropdownButtonFormField<int>(
    initialValue: value ?? 0,
    decoration: const InputDecoration(
      labelText: 'Día de visita',
      helperText: 'Día habitual de visita del preventista',
      prefixIcon: Icon(Icons.event_repeat),
      border: OutlineInputBorder(),
    ),
    items: [
      const DropdownMenuItem(value: 0, child: Text('Sin asignar')),
      for (final dia in diasVisita.entries)
        DropdownMenuItem(value: dia.key, child: Text(dia.value)),
    ],
    onChanged: onChanged == null
        ? null
        : (dia) => onChanged!(dia == 0 ? null : dia),
  );
}

class SaleModeField extends StatelessWidget {
  const SaleModeField({super.key, required this.value, required this.onChanged});
  final String value;
  final ValueChanged<String>? onChanged;

  @override
  Widget build(BuildContext context) => DropdownButtonFormField<String>(
    key: const Key('modo-venta'),
    initialValue: modosVenta.containsKey(value) ? value : 'preventa',
    isExpanded: true,
    decoration: const InputDecoration(
      labelText: 'Cómo le vendemos',
      helperText: 'A los de venta directa se les avisa el día anterior a la visita',
      prefixIcon: Icon(Icons.local_shipping_outlined),
      border: OutlineInputBorder(),
    ),
    items: [
      for (final modo in modosVenta.entries)
        DropdownMenuItem(value: modo.key, child: Text(modo.value, overflow: TextOverflow.ellipsis)),
    ],
    onChanged: onChanged == null ? null : (modo) => onChanged!(modo ?? 'preventa'),
  );
}
