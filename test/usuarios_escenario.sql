-- Escenario: usuarios desde la app (lista, editar, baja con clientes pasados, reactivar, registrar) y asignar
-- clientes en tanda (también al administrador). Todo se deshace.
\set ON_ERROR_STOP 1
begin;
select id as admin from usuarios where rol='administrador' and activo order by id limit 1 \gset
select id as prev, email as prev_email from usuarios where rol='preventista' and activo order by id limit 1 \gset
select id as c1 from clientes where activo order by nombre_comercio, id limit 1 \gset
select id as c2 from clientes where activo and id <> :'c1' order by nombre_comercio, id limit 1 \gset
create temp table r(paso text, ok boolean) on commit drop;
grant all on r to authenticated;

set session_replication_role = replica;
update clientes set preventista_id = :'prev' where id in (:'c1', :'c2');
set session_replication_role = origin;

-- 1) Lista (solo el administrador).
set local role authenticated;
select set_config('request.jwt.claim.sub', :'admin', true);
insert into r select 'lista', usuarios_listar() @> jsonb_build_array(jsonb_build_object('id', :'admin', 'yo', true))
  and usuarios_listar() @> jsonb_build_array(jsonb_build_object('id', :'prev', 'yo', false, 'activo', true));

-- 2) Asignar en tanda al administrador; el preventista no puede.
select clientes_asignar(array[:'c1', :'c2']::uuid[], :'admin') as n \gset
insert into r select 'asignar_admin', :n = 2
  and (select count(*) from clientes where id in (:'c1', :'c2') and preventista_id = :'admin') = 2;
select clientes_asignar(array[:'c1', :'c2']::uuid[], :'prev') as n2 \gset
select set_config('request.jwt.claim.sub', :'prev', true);
do $$ begin perform clientes_asignar('{}', auth.uid()); raise exception 'debió fallar';
exception when others then if sqlerrm <> 'Solo el administrador puede asignar clientes' then raise; end if; end $$;
insert into r select 'preventista_no_asigna', :n2 = 2;

-- 3) Editar permisos.
select set_config('request.jwt.claim.sub', :'admin', true);
select usuario_editar(:'prev', 'Martín', 'Prueba', true, true, false);
insert into r select 'editar', (select nombre = 'Martín' and puede_catalogo_general and puede_deposito
  from usuarios where id = :'prev');

-- 4) Baja con sus clientes pasados al administrador: queda inactivo y lo sabe ("mi_usuario_activo").
select usuario_activar(:'prev', false, :'admin') as movidos \gset
insert into r select 'baja', :movidos >= 2 and (select not activo from usuarios where id = :'prev')
  and not exists(select 1 from clientes where preventista_id = :'prev');
select set_config('request.jwt.claim.sub', :'prev', true);
insert into r select 'sabe_que_no', not mi_usuario_activo();

-- 5) No se puede dar de baja a uno mismo; reactivar.
select set_config('request.jwt.claim.sub', :'admin', true);
do $$ begin perform usuario_activar(auth.uid(), false); raise exception 'debió fallar';
exception when others then if sqlerrm <> 'No podés darte de baja a vos mismo' then raise; end if; end $$;
select usuario_activar(:'prev', true);
select set_config('request.jwt.claim.sub', :'prev', true);
insert into r select 'reactivar', mi_usuario_activo();

-- 6) Registrar los datos de un usuario recién creado en el login.
reset role;
set session_replication_role = replica;
delete from usuarios where id = :'prev';
set session_replication_role = origin;
set local role authenticated;
select set_config('request.jwt.claim.sub', :'admin', true);
select usuario_registrar(:'prev', :'prev_email', 'Nuevo', '', 'preventista', false, true, false);
insert into r select 'registrar', (select nombre = 'Nuevo' and apellido is null and activo and puede_deposito
  and rol = 'preventista' from usuarios where id = :'prev');

reset role;
select coalesce(string_agg(paso, ', ') filter (where ok is not true), '') as fallas,
  bool_and(ok) and count(*) = 8 as todo_ok from r \gset
\if :todo_ok \else \echo 'FALLA en:' :'fallas' \quit \endif
rollback;
\echo ESCENARIO_OK
