# 1.19.0 — Catálogo web: ofertas, nombres, limpieza y "Lo que comprás siempre"

- **Ofertas**: lo que en un catálogo sale más barato que su lista base (por ejemplo, excepciones en "promo" sobre
  "normal" o "interior") aparece en el carril **Ofertas de la semana**, con el cartel "Oferta" y el precio de la base
  **tachado** ("antes $…"). En el catálogo general se puede apagar el precio tachado (al crearlo o con **Editar**);
  en el del cliente se muestra siempre.
- **Catálogo general con nombre**: el nombre es para reconocerlo (por ejemplo "Zona lejana · Leales"); el cliente no
  lo ve. Se cambia con **Editar** sin cambiar el enlace.
- **Limpieza**: "Anteriores" queda plegado; cada catálogo vencido o revocado tiene **Borrar**, y está **Borrar
  vencidos** para todos de una vez. Cada catálogo muestra cuántas veces se abrió y cuándo fue la última.
- **Lo que comprás siempre** (catálogo del cliente): carril con lo que más llevó en los últimos 60 días ("Llevaste
  6") y el botón **Repetir mi último pedido**, que carga su último pedido entregado con los precios de hoy.

Migración: `20261208010000_catalogo_ofertas_y_compras`. Sitio web: volver a publicar `dist/testing` y
`dist/produccion`. Pruebas: `test/catalogo_ofertas_escenario.sql`, `catalogo/test/alberdi.test.js`,
`test/general_catalog_test.dart`.
