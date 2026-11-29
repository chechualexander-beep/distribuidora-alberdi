# 1.21.0 — Contactar clientes

Para que no se pasen por alto clientes (a veces zonas enteras) a los que había que mandar mensaje o catálogo.

- **Cómo le vendemos** (ficha del cliente): Preventa, Venta directa (se le vende del vehículo, sin pedido previo)
  o "Venta directa y a veces preventa". Se llenó solo con lo que compró en los últimos 60 días; se corrige a mano.
  El preventista también lo puede cambiar en sus clientes.
- **Contactar clientes** (Inicio → Ventas → Contactar; en Hoy: "N para contactar"):
  - **Visitás hoy**: los que tienen hoy como día de visita.
  - **Avisar hoy**: los de venta directa (y mixtos) que se visitan mañana; el sábado, los del lunes.
  - Cada uno con **Enviar** (abre WhatsApp con el mensaje escrito y lo marca "Enviado"), y en el menú
    **Respondió** / **Visitado**. Filtros Todos / Faltan / Hechos y, para el administrador, por preventista.
    Abajo avisa cuántos clientes no tienen día de visita.
- **Enviar a un grupo**: por día de visita o por zona (y "solo venta directa"), con vista previa y la tanda uno
  por uno ("Enviar al siguiente"). WhatsApp no permite mandar en tanda desde un teléfono común.
- **Mensaje y catálogo**: mensajes guardados ("Aviso de visita", "Ofertas", "Hace mucho que no pide" y los
  propios; el administrador puede compartir los suyos), con {nombre} {comercio} {zona} {dia} {cuando} {enlace}.
  Catálogo: **el propio** de cada cliente (con "Lo que comprás siempre"), uno **general**, o **sin catálogo**.
- **Enlaces guardados**: el catálogo general y el propio del cliente ya se pueden volver a mandar desde cualquier
  aparato (antes solo desde el que los creó). El enlace propio que se manda desde Contactar dura 36 horas
  (alcanza para avisar el día anterior); si el cliente ya tiene uno vigente, se le alarga el mismo.
  Si un cliente no tiene catálogo propio, el administrador lo arma solo con su lista habitual; el preventista
  puede mandarlo sin catálogo.

Migración: `20261210010000_contactar_clientes`. Pruebas: `test/contactar_clientes_escenario.sql`,
`test/contact_test.dart`.
