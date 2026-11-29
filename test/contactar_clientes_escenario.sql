-- Escenario: Contactar clientes (lista del día, marcas, mensajes guardados y enlaces para mandar). Todo se deshace.
\set ON_ERROR_STOP 1
begin;
select id as admin from usuarios where rol='administrador' and activo order by id limit 1 \gset
select id as prev from usuarios where rol='preventista' and activo order by id limit 1 \gset
-- Cuatro clientes activos cualesquiera: tres pasan a ser del preventista y uno de otro (se deshace al final).
select id as cli from clientes where activo order by nombre_comercio, id limit 1 \gset
select id as cli2 from clientes where activo and id <> :'cli' order by nombre_comercio, id limit 1 \gset
select id as cli3 from clientes where activo and id not in (:'cli', :'cli2') order by nombre_comercio, id limit 1 \gset
select id as ajeno from clientes where activo and id not in (:'cli', :'cli2', :'cli3') order by nombre_comercio, id limit 1 \gset
create temp table r(paso text, ok boolean) on commit drop;
grant all on r to authenticated, anon;

-- Preparación: lunes 30/11/2026. cli se visita el lunes; cli2 (venta directa) y cli3 (preventa) el martes.
-- Nadie con domingo, para el caso del sábado.
set session_replication_role = replica;
update clientes set dia_visita = null where dia_visita = 7;
update clientes set preventista_id = :'prev' where id in (:'cli', :'cli2', :'cli3');
update clientes set preventista_id = :'admin' where id = :'ajeno';
update clientes set dia_visita = 1, modo_venta = 'preventa' where id = :'cli';
update clientes set dia_visita = 2, modo_venta = 'venta_directa' where id = :'cli2';
update clientes set dia_visita = 2, modo_venta = 'preventa' where id = :'cli3';
update clientes set dia_visita = 1 where id = :'ajeno';
delete from contactos_clientes where cliente_id in (:'cli', :'cli2', :'cli3', :'ajeno');
delete from catalogos_clientes where cliente_id = :'cli';
set session_replication_role = origin;

-- 1) Lista del lunes para el preventista.
set local role authenticated;
select set_config('request.jwt.claim.sub', :'prev', true);
select contactar_dia('2026-11-30') as d \gset
insert into r select 'lista_lunes',
 (:'d'::jsonb->>'manana') = '2026-12-01'
 and (:'d'::jsonb->'visitar') @> jsonb_build_array(jsonb_build_object('id', :'cli'))
 and (:'d'::jsonb->'avisar') @> jsonb_build_array(jsonb_build_object('id', :'cli2', 'modo_venta', 'venta_directa'))
 and not (:'d'::jsonb->'avisar') @> jsonb_build_array(jsonb_build_object('id', :'cli3'))
 and not (:'d'::jsonb->'visitar') @> jsonb_build_array(jsonb_build_object('id', :'ajeno'));
insert into r select 'solo_los_suyos', not exists(
 select 1 from jsonb_array_elements((:'d'::jsonb->'visitar') || (:'d'::jsonb->'avisar')) e
 where e->>'preventista_id' is distinct from :'prev');

-- 2) Sábado: sin clientes de domingo, se avisa a los del lunes.
select contactar_dia('2026-12-05')->>'manana' as m \gset
insert into r select 'sabado_lunes', :'m' = '2026-12-07';

-- 3) Marcar enviado y quitarlo; un cliente ajeno no.
select contactar_marcar(:'cli', 'enviado', false, 'Aviso de visita', '2026-11-30');
select contactar_marcar(:'cli', 'respondio', false, null, '2026-11-30');
insert into r select 'marcar', (select e->'hecho' = '["enviado","respondio"]'::jsonb
 from jsonb_array_elements(contactar_dia('2026-11-30')->'visitar') e where e->>'id' = :'cli');
select contactar_marcar(:'cli', 'respondio', true, null, '2026-11-30');
insert into r select 'quitar', (select e->'hecho' = '["enviado"]'::jsonb
 from jsonb_array_elements(contactar_dia('2026-11-30')->'visitar') e where e->>'id' = :'cli');
select set_config('e.ajeno', :'ajeno', true);
do $$ begin perform contactar_marcar(current_setting('e.ajeno')::uuid, 'enviado'); raise exception 'debió fallar';
exception when others then if sqlerrm <> 'Ese cliente no es tuyo' then raise; end if; end $$;
insert into r values ('ajeno_no', true);

-- 4) Mensajes: los de la app; uno propio (no se comparte si no es administrador); borrar.
select mensaje_guardar(null, 'Mi aviso', 'Hola {nombre}, mañana paso', true) as mid \gset
insert into r select 'mensajes', jsonb_array_length(jsonb_path_query_array(mensajes_listar(), '$[*] ? (@.de_la_app == true)')) >= 3
 and mensajes_listar() @> jsonb_build_array(jsonb_build_object('id', :'mid', 'mia', true, 'compartida', false));
select set_config('request.jwt.claim.sub', :'admin', true);
insert into r select 'mensaje_privado', not mensajes_listar() @> jsonb_build_array(jsonb_build_object('id', :'mid'));
select set_config('request.jwt.claim.sub', :'prev', true);
select (mensajes_listar()->0->>'id') as app_id \gset
select set_config('e.app', :'app_id', true);
do $$ begin perform mensaje_borrar(current_setting('e.app')::uuid); raise exception 'debió fallar';
exception when others then if sqlerrm <> 'Ese mensaje no se puede borrar' then raise; end if; end $$;
select mensaje_borrar(:'mid');
insert into r select 'mensaje_borrado', not mensajes_listar() @> jsonb_build_array(jsonb_build_object('id', :'mid'));

-- 5) Enlace propio: sin catálogo, el preventista no puede; el administrador lo arma (36 horas) y se reusa.
select set_config('e.cli', :'cli', true);
do $$ begin perform contactar_enlace_cliente(current_setting('e.cli')::uuid); raise exception 'debió fallar';
exception when others then if sqlerrm not like 'Este cliente no tiene catálogo propio%' then raise; end if; end $$;
select set_config('request.jwt.claim.sub', :'admin', true);
select contactar_enlace_cliente(:'cli') as e1 \gset
select contactar_enlace_cliente(:'cli') as e2 \gset
insert into r select 'enlace_nuevo', (:'e1'::jsonb->>'nuevo')::boolean
 and (:'e1'::jsonb->>'vence_at')::timestamptz > now() + interval '35 hours'
 and (:'e2'::jsonb->>'token') = (:'e1'::jsonb->>'token') and not (:'e2'::jsonb->>'nuevo')::boolean;
select :'e1'::jsonb->>'token' as tok \gset
set local role anon;
insert into r select 'enlace_abre', (obtener_catalogo_cliente(:'tok')->>'nombre_comercio') is not null;
-- Si al guardado le quedan 5 horas, se alarga el mismo (no se corta el que ya tiene el cliente).
reset role;
update catalogos_clientes set vence_at = now() + interval '5 hours' where cliente_id = :'cli';
set local role authenticated;
select set_config('request.jwt.claim.sub', :'prev', true);
select contactar_enlace_cliente(:'cli') as e3 \gset
insert into r select 'enlace_alargado', (:'e3'::jsonb->>'token') = :'tok'
 and (:'e3'::jsonb->>'vence_at')::timestamptz > now() + interval '35 hours';

-- 6) Catálogo general: el enlace queda guardado para mandarlo desde cualquier aparato.
select set_config('request.jwt.claim.sub', :'admin', true);
select crear_catalogo_general('Martes', 'normal', '{}', '{}', '5493794000000') as g \gset
insert into r select 'general_guardado', contactar_catalogos_generales() @> jsonb_build_array(
 jsonb_build_object('id', :'g'::jsonb->>'id', 'token', :'g'::jsonb->>'token'));

-- 7) El preventista cambia cómo le vendemos a su cliente.
select set_config('request.jwt.claim.sub', :'prev', true);
update clientes set modo_venta = 'mixta' where id = :'cli3';
reset role;
insert into r select 'modo_venta', (select modo_venta from clientes where id = :'cli3') = 'mixta';

select coalesce(string_agg(paso, ', ') filter (where ok is not true), '') as fallas,
  bool_and(ok) and count(*) = 14 as todo_ok from r \gset
\if :todo_ok \else \echo 'FALLA en:' :'fallas' \quit \endif
rollback;
\echo ESCENARIO_OK
