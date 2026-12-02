-- Escenario: en preventa se entrega más del mismo producto ("10 del pedido + 2 adicionales"), al precio del pedido.
-- Todo se deshace.
\set ON_ERROR_STOP 1
begin;
select u.id as adm from usuarios u where u.rol='administrador' and u.activo order by u.id limit 1 \gset
select u.id as prev, c.id as cli from usuarios u join clientes c on c.preventista_id=u.id and c.activo
  where u.rol='preventista' and u.activo order by c.nombre_comercio limit 1 \gset
select id as pa, precio_normal as qa from productos where activo and visible_preventistas and precio_normal>10 order by nombre limit 1 \gset
select id as veh from ubicaciones_stock where codigo='vehiculo' \gset
set session_replication_role = replica;
delete from stock_movimientos where producto_id = :'pa';
delete from stock_actual where producto_id = :'pa';
update productos set control_stock=false, fracciona_de=null, unidades_por_origen=null where id = :'pa';
update productos set fracciona_de=null, unidades_por_origen=null where fracciona_de = :'pa';
update viajes_vehiculo set estado='cerrado', cerrado_at=clock_timestamp() where estado='abierto';
set session_replication_role = origin;
create temp table r(paso text, ok boolean) on commit drop;
grant all on r to authenticated;

-- Pedido de preventa de 10 unidades, facturado, a un precio distinto del de hoy (qa - 5).
set local role authenticated;
select set_config('request.jwt.claim.sub', :'prev', true);
select crear_pedido_sin_conexion(gen_random_uuid(), :'cli', 'normal', 'pedido', '', current_date,
  jsonb_build_array(jsonb_build_object('producto_id',:'pa','cantidad',10,'precio_unitario',:qa,'subtotal',10*:qa,'tipo_precio','normal')),
  now()) as p1 \gset
reset role;
set session_replication_role = replica;
update pedido_detalles set precio_unitario = :qa - 5, subtotal = 10 * (:qa - 5), cantidad_facturada = 10 where pedido_id = :'p1';
update pedidos set facturado = true where id = :'p1';
set session_replication_role = origin;

-- Entrega: 10 del pedido + 2 adicionales del mismo producto.
set local role authenticated;
select set_config('request.jwt.claim.sub', :'adm', true);
select jsonb_agg(jsonb_build_object('detalle_id',id,'cantidad_entregada',10)) as o1 from pedido_detalles where pedido_id=:'p1' \gset
select finalizar_gestion_sin_conexion(gen_random_uuid(), :'p1', now(), 'pendiente', :'o1',
  jsonb_build_array(jsonb_build_object('producto_id',:'pa','cantidad_entregada',2,'tipo_precio','normal')),
  'sin_pago', 'sin_senal', null) is not null as x1 \gset
reset role;
insert into r select 'adicional_al_precio_del_pedido', exists(select 1 from pedido_detalles where pedido_id=:'p1'
  and agregado_en_entrega and producto_id=:'pa' and cantidad_entregada=2 and precio_unitario = :qa - 5);
insert into r select 'original_entregado', exists(select 1 from pedido_detalles where pedido_id=:'p1'
  and not agregado_en_entrega and cantidad_entregada=10);
insert into r select 'resultado', (select resultado_entrega from pedidos where id=:'p1') = 'entregado';
insert into r select 'stock_12', (select cantidad from stock_actual where ubicacion_id=:'veh' and producto_id=:'pa') = -12
  or (select coalesce(sum(cantidad),0) from stock_actual where producto_id=:'pa') = -12;
insert into r select 'saldo', (select saldo_pendiente from saldos_pendientes_pedidos where pedido_id=:'p1') = 12 * (:qa - 5);

select coalesce(string_agg(paso, ', ') filter (where ok is not true), '') as fallas,
  bool_and(ok) and count(*) = 5 as todo_ok from r \gset
\if :todo_ok \else \echo 'FALLA en:' :'fallas' \quit \endif
rollback;
\echo ESCENARIO_OK
