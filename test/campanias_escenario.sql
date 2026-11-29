-- Escenario: campañas (armar, agregar/quitar, enviado = contacto del día, apertura por cliente, pidió, permisos).
-- Todo se deshace.
\set ON_ERROR_STOP 1
begin;
select id as admin from usuarios where rol='administrador' and activo order by id limit 1 \gset
select id as prev from usuarios where rol='preventista' and activo order by id limit 1 \gset
select id as cli from clientes where activo order by nombre_comercio, id limit 1 \gset
select id as cli2 from clientes where activo and id <> :'cli' order by nombre_comercio, id limit 1 \gset
select id as ajeno from clientes where activo and id not in (:'cli', :'cli2') order by nombre_comercio, id limit 1 \gset
create temp table r(paso text, ok boolean) on commit drop;
grant all on r to authenticated, anon;

set session_replication_role = replica;
update usuarios set puede_catalogo_general = true where id = :'prev';
update clientes set preventista_id = :'prev' where id in (:'cli', :'cli2');
update clientes set preventista_id = :'admin' where id = :'ajeno';
delete from contactos_clientes where cliente_id in (:'cli', :'cli2');
set session_replication_role = origin;

-- 1) El preventista habilitado crea un catálogo general y la campaña con sus dos clientes.
set local role authenticated;
select set_config('request.jwt.claim.sub', :'prev', true);
select crear_catalogo_general('Promo jueves', 'normal', '{}', '{}', '5493794000000') as g \gset
select :'g'::jsonb->>'id' as gid, :'g'::jsonb->>'token' as tok \gset
select campania_guardar(null, 'Recuperar jueves', :'gid', 'Hola {nombre}: {enlace}', array[:'cli', :'cli2']::uuid[]) as cid \gset
insert into r select 'crear', (select (e->>'total')::int = 2 and e->>'estado' = 'activa' and e->>'token' = :'tok'
  from jsonb_array_elements(campanias_listar()) e where e->>'id' = :'cid');

-- 2) No puede agregar un cliente ajeno.
select set_config('e.cid', :'cid', true), set_config('e.ajeno', :'ajeno', true);
do $$ begin perform campania_guardar(current_setting('e.cid')::uuid, 'X', null, '', array[current_setting('e.ajeno')::uuid]);
  raise exception 'debió fallar';
exception when others then if sqlerrm not like 'Hay clientes que no son tuyos%' then raise; end if; end $$;
insert into r values ('ajeno_no', true);

-- 3) Enviar a cli: queda enviado en la campaña y como contacto del día.
select campania_enviado(:'cid', :'cli');
select campania_detalle(:'cid') as d \gset
insert into r select 'enviado', (select k->>'enviado_at' is not null from jsonb_array_elements(:'d'::jsonb->'clientes') k
  where k->>'id' = :'cli');
insert into r select 'contacto_del_dia', (select k->>'contactado_hoy' from jsonb_array_elements(campania_detalle(:'cid')->'clientes') k
  where k->>'id' = :'cli')::boolean;

-- 4) Apertura por cliente: el enlace con la marca de cli2 cuenta para cli2.
select k->>'ref' as ref2 from jsonb_array_elements(:'d'::jsonb->'clientes') k where k->>'id' = :'cli2' \gset
set local role anon;
select (obtener_catalogo_general(:'tok', :'ref2')->>'nombre') is not null as abre \gset
select (obtener_catalogo_general(:'tok', 'ffffffffffff')->>'nombre') is not null as abre2 \gset
set local role authenticated;
insert into r select 'apertura', :'abre'::boolean and :'abre2'::boolean
  and (select (k->>'aperturas')::int = 1 and k->>'ultima_apertura' is not null
       from jsonb_array_elements(campania_detalle(:'cid')->'clientes') k where k->>'id' = :'cli2')
  and (select (e->>'abrieron')::int = 1 from jsonb_array_elements(campanias_listar()) e where e->>'id' = :'cid');

-- 5) Pidió: un pedido de cli2 después de crear la campaña.
reset role;
set session_replication_role = replica;
insert into pedidos(cliente_id, preventista_id, tipo_precio, estado, created_at)
values (:'cli2', :'prev', 'normal', 'pendiente', now() + interval '1 minute');
set session_replication_role = origin;
set local role authenticated;
select set_config('request.jwt.claim.sub', :'prev', true);
insert into r select 'pidio', (select (e->>'pidieron')::int = 1 from jsonb_array_elements(campanias_listar()) e where e->>'id' = :'cid');

-- 6) Candidatos: los suyos, y dice en qué campaña activa están.
insert into r select 'candidatos', (select x->'en_campanias' = '["Recuperar jueves"]'::jsonb
  from jsonb_array_elements(campania_candidatos()) x where x->>'id' = :'cli')
  and not exists(select 1 from jsonb_array_elements(campania_candidatos()) x where x->>'id' = :'ajeno');

-- 7) Quitar un cliente, terminar (ya no cuenta aperturas) y que otro preventista no la vea.
select campania_guardar(:'cid', 'Recuperar jueves', null, 'Hola {nombre}: {enlace}', '{}', array[:'cli']::uuid[]);
select campania_terminar(:'cid');
set local role anon;
select obtener_catalogo_general(:'tok', :'ref2') is not null as x \gset
set local role authenticated;
insert into r select 'quitar_terminar', (select (e->>'total')::int = 1 and e->>'estado' = 'terminada'
  from jsonb_array_elements(campanias_listar()) e where e->>'id' = :'cid')
  and (select (k->>'aperturas')::int from jsonb_array_elements(campania_detalle(:'cid')->'clientes') k) = 1;
select set_config('request.jwt.claim.sub', :'admin', true);
insert into r select 'admin_ve', exists(select 1 from jsonb_array_elements(campanias_listar()) e where e->>'id' = :'cid');

-- 8) Sin el permiso de catálogos generales no puede armar campañas.
reset role;
update usuarios set puede_catalogo_general = false where id = :'prev';
set local role authenticated;
select set_config('request.jwt.claim.sub', :'prev', true);
do $$ begin perform campania_guardar(null, 'Y', null, '', '{}'); raise exception 'debió fallar';
exception when others then if sqlerrm not like 'No tenés permiso para armar campañas%' then raise; end if; end $$;
insert into r values ('sin_permiso', true);

reset role;
select coalesce(string_agg(paso, ', ') filter (where ok is not true), '') as fallas,
  bool_and(ok) and count(*) = 10 as todo_ok from r \gset
\if :todo_ok \else \echo 'FALLA en:' :'fallas' \quit \endif
rollback;
\echo ESCENARIO_OK
