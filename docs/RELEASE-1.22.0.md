# 1.22.0 — Campañas

Para que el preventista arme sus propias campañas antes de salir a visitar, y el cliente vaya viendo los productos.

- **Campañas** (Contactar → Campañas): las arma el administrador y el preventista habilitado para catálogos generales
  (sin pedir permiso cada vez). Una campaña es un **catálogo general** (uno que ya tenga o uno nuevo, creado ahí
  mismo) + un **mensaje** + los **clientes** que se elijan.
- **Agregar clientes**: por día de visita, zona, localidad, "no compran hace 15/30/60 días" y "Buscar uno", con el
  filtro Todos / Preventa / Venta directa (los mixtos entran en los dos). Se quita a mano el que no va. Avisa si
  el cliente no tiene celular o si ya está en otra campaña activa.
- **Enviar**: uno por uno ("Enviar al siguiente"), desde el teléfono o la PC, otro día también. Cuenta como
  contacto del día (aparece "Enviado" en Contactar).
- **Quién lo abrió**: cada cliente recibe el enlace con una marca propia ("&c=…"); la campaña muestra quién lo
  abrió, cuántas veces y cuándo. **Pidió**: tiene un pedido cargado mientras duró la campaña.
- Campañas activas (hasta que vence el catálogo, 7 días) y anteriores; **Terminar**, **Reabrir**, **Cambiar
  clientes o mensaje**, **Repetir con otro catálogo** y **Borrar**.

Migración: `20261211010000_campanias`. Sitio web: volver a publicar `sitio-testing` y `sitio-produccion`
(cuenta las aperturas con la marca del cliente; si la base todavía no tiene campañas, abre igual).
Pruebas: `test/campanias_escenario.sql`, `test/contact_test.dart`, `catalogo/test/alberdi.test.js`.
