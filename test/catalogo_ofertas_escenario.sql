-- Escenario: ofertas (precio de antes), nombre editable, borrar catálogos generales, aperturas y
-- "Lo que comprás siempre" en el catálogo del cliente. Todo se deshace.
\set ON_ERROR_STOP 1
begin;
select id as admin from usuarios where rol='administrador' and activo order by id limit 1 \gset
select u.id as prev, c.id as cli from usuarios u join clientes c on c.preventista_id = u.id and c.activo
 where u.rol='preventista' and u.activo order by c.nombre_comercio limit 1 \gset
select id as p1, precio_normal as pn, precio_promo as pp from productos
 where activo and visible_preventistas and precio_promo > 0 and precio_normal > precio_promo order by nombre limit 1 \gset
select id as p2 from productos where activo and visible_preventistas and precio_normal > 0 and id <> :'p1'
 order by nombre limit 1 \gset
create temp table r(paso text, ok boolean) on commit drop;
grant all on r to authenticated, anon;

-- 1) Catálogo general: base normal, P1 en promo → oferta con el precio normal tachado.
set local role authenticated;
select set_config('request.jwt.claim.sub', :'admin', true);
select crear_catalogo_general('Cercanía', 'normal', '{}', jsonb_build_object(:'p1', 'promo'), '5493794000000') as g \gset
select :'g'::jsonb->>'token' as tok, :'g'::jsonb->>'id' as gid \gset
set local role anon;
select obtener_catalogo_general(:'tok') as c \gset
insert into r select 'oferta_general',
 (select (e->>'precio')::numeric = :pp and (e->>'precio_antes')::numeric = :pn
  from jsonb_array_elements(:'c'::jsonb->'productos') e where e->>'id' = :'p1')
 and (select e->'precio_antes' = 'null'::jsonb from jsonb_array_elements(:'c'::jsonb->'productos') e where e->>'id' = :'p2');
select obtener_catalogo_general(:'tok') is not null as x \gset
set local role authenticated;
insert into r select 'aperturas', exists(select 1 from listar_catalogos_generales() where id = :'gid'
 and aperturas = 2 and ultima_apertura is not null and ofertas >= 1 and mostrar_precio_antes);

-- 2) Cambiar el nombre y apagar el precio de antes.
select editar_catalogo_general(:'gid', 'Zona lejana · Leales', false);
set local role anon;
select obtener_catalogo_general(:'tok') as c \gset
set local role authenticated;
insert into r select 'editar', exists(select 1 from listar_catalogos_generales() where id = :'gid'
  and nombre = 'Zona lejana · Leales' and not mostrar_precio_antes)
 and (select e->'precio_antes' = 'null'::jsonb from jsonb_array_elements(:'c'::jsonb->'productos') e where e->>'id' = :'p1');

-- 3) Borrar: el activo no (primero revocar); revocado sí; "todos" borra los vencidos o revocados.
select set_config('e.gid', :'gid', true);
do $$ begin perform borrar_catalogos_generales(current_setting('e.gid')::uuid); raise exception 'debió fallar';
exception when others then if sqlerrm not like 'Ese catálogo está activo%' then raise; end if; end $$;
select revocar_catalogo_general(:'gid');
select borrar_catalogos_generales(:'gid') = 1 as b1 \gset
insert into r select 'borrar_uno', :'b1'::boolean and not exists(select 1 from listar_catalogos_generales() where id = :'gid');
select crear_catalogo_general('Otro', 'normal', '{}', '{}', '5493794000000')->>'id' as g2 \gset
select revocar_catalogo_general(:'g2');
select borrar_catalogos_generales() >= 1 as b2 \gset
insert into r select 'borrar_todos', :'b2'::boolean
 and not exists(select 1 from listar_catalogos_generales() where estado <> 'activo');

-- 4) Catálogo del cliente: base normal + P1 en promo; compró P2 ×5 y P1 ×3 hace 5 días, y P1 ×1 hace 90.
reset role;
set session_replication_role = replica;
delete from catalogos_clientes where cliente_id = :'cli';
insert into catalogos_clientes(cliente_id, base, categorias, productos, token_hash, responsable_id, activo, vence_at)
values (:'cli', 'normal', '{}', jsonb_build_object(:'p1', 'promo'),
 encode(sha256(convert_to(repeat('a', 64), 'UTF8')), 'hex'), :'admin', true, now() + interval '1 day');
insert into pedidos(id, cliente_id, preventista_id, tipo_precio, estado, facturado, tipo_operacion, resultado_entrega,
  fecha_finalizacion, created_at) values
 ('00000000-0000-4000-8000-0000000000c1', :'cli', :'prev', 'normal', 'entregado', true, 'pedido', 'entregado',
  now() - interval '90 days', now() - interval '91 days'),
 ('00000000-0000-4000-8000-0000000000c2', :'cli', :'prev', 'normal', 'entregado', true, 'pedido', 'entregado',
  now() - interval '5 days', now() - interval '6 days');
insert into pedido_detalles(pedido_id, producto_id, cantidad, precio_unitario, subtotal, cantidad_entregada,
  cantidad_no_entregada, importe_comision, agregado_en_entrega) values
 ('00000000-0000-4000-8000-0000000000c1', :'p1', 1, 1, 1, 1, 0, 0, false),
 ('00000000-0000-4000-8000-0000000000c2', :'p2', 5, 1, 5, 5, 0, 0, false),
 ('00000000-0000-4000-8000-0000000000c2', :'p1', 3, 1, 3, 3, 0, 0, false);
-- Que los pedidos de prueba sean los únicos recientes de este cliente.
update pedidos set fecha_finalizacion = fecha_finalizacion - interval '400 days', created_at = created_at - interval '400 days'
 where cliente_id = :'cli' and id not in ('00000000-0000-4000-8000-0000000000c1', '00000000-0000-4000-8000-0000000000c2');
set session_replication_role = origin;
set local role anon;
select obtener_catalogo_cliente(repeat('a', 64)) as k \gset
insert into r select 'cliente_oferta',
 (select (e->>'precio')::numeric = :pp and (e->>'precio_antes')::numeric = :pn
  from jsonb_array_elements(:'k'::jsonb->'productos') e where e->>'id' = :'p1');
insert into r select 'habituales', (:'k'::jsonb->'habituales'->0->>'id') = :'p2'
 and (:'k'::jsonb->'habituales'->0->>'cantidad')::numeric = 5
 and (:'k'::jsonb->'habituales'->1->>'id') = :'p1' and (:'k'::jsonb->'habituales'->1->>'cantidad')::numeric = 3
 and jsonb_array_length(:'k'::jsonb->'habituales') = 2;
insert into r select 'ultimo_pedido', jsonb_array_length(:'k'::jsonb->'ultimo_pedido') = 2
 and :'k'::jsonb->'ultimo_pedido' @> jsonb_build_array(jsonb_build_object('id', :'p2', 'cantidad', 5));

reset role;
select coalesce(string_agg(paso, ', ') filter (where ok is not true), '') as fallas,
  bool_and(ok) and count(*) = 8 as todo_ok from r \gset
\if :todo_ok \else \echo 'FALLA en:' :'fallas' \quit \endif
rollback;
\echo ESCENARIO_OK
