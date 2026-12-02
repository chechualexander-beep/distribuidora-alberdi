# 1.23.0 — Entregas con adicionales, clientes del administrador y usuarios desde la PC

- **Modificar entrega (preventa)**: se puede entregar más del mismo producto. Si el pedido tenía 10 y se escribe 12,
  queda "10 del pedido + 2 adicionales" **al precio del pedido**: suman al total y al saldo, se descuentan del
  vehículo y no cambian la factura ya hecha (igual que un producto agregado en la entrega). En venta directa sigue
  igual (adicionales a la lista de hoy).
- **Compartir el pedido por WhatsApp**: ya entregado, muestra lo entregado; los productos agregados en la entrega
  salen con su importe (antes, $0) y el total los incluye.
- **Clientes del administrador**: en la ficha del cliente, "Asignado a" incluye al administrador. **Asignar
  clientes** (Clientes → ⇄, y en la PC en Herramientas): elegir varios (buscar, filtrar de quién son, "elegir los que
  se ven") y pasarlos a un preventista o a uno mismo. En Contactar, A un grupo y Campañas el administrador filtra
  "Mis clientes / De preventistas / Todos". Las ventas del administrador no llevan comisión (ya era así) y no
  aparece en Comisiones.
- **Usuarios (solo en la PC, solo el administrador)**: dar de alta un preventista (email, contraseña inicial,
  permisos), editar nombre y permisos, cambiar contraseña, **dar de baja** (pasando sus clientes a otro) y
  reactivar. Cada alta, baja o contraseña pide la contraseña del administrador. Usa la función del servidor
  `gestionar-usuarios` (se instala con el Paso).
- **Teléfono de un usuario dado de baja**: con internet, al abrir, al volver a la app o en menos de 5 minutos,
  borra los datos guardados (clientes, precios, saldos, pendientes) y vuelve al ingreso con el aviso. Su login queda
  bloqueado. **Preventistas sin internet**: si pasan más de 3 días sin poder comprobar su usuario, la app se bloquea
  hasta que se conecte (lo guardado no se borra). El administrador no tiene ese límite.

Migraciones: `20261212010000_entrega_adicionales`, `20261212020000_usuarios_y_asignar`. Función:
`supabase/functions/gestionar-usuarios`. Pruebas: `test/entrega_adicionales_escenario.sql`,
`test/usuarios_escenario.sql`, `test/users_test.dart`, `test/order_share_text_test.dart`,
`test/offline_session_test.dart`, `test/contact_test.dart`, `test/manage_order_load_test.dart`.
