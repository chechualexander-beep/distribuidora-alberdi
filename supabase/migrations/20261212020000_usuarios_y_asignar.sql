-- 1.23.0: usuarios desde la app (solo administrador, solo en la PC) y asignar clientes en tanda (también al
-- administrador, que tiene clientes propios; sus ventas no llevan comisión: ver comision_cero_administrador).
-- El login (crear, bloquear, contraseña) lo hace la función del servidor "gestionar-usuarios" con la clave
-- secreta; estas funciones hacen la parte de la base con el permiso del administrador que la llama.

-- ¿Sigo activo? Lo pregunta la app al abrir, al volver y cada tanto: si da false, se borra lo guardado en el
-- teléfono y se cierra la sesión. (Las demás consultas ya fallan para un usuario dado de baja.)
create function public.mi_usuario_activo() returns boolean
language sql stable security definer set search_path=public,pg_temp as $$
  select coalesce((select u.activo is true from public.usuarios u where u.id = auth.uid()), false)
$$;

create function public.usuarios_listar() returns jsonb
language sql stable security definer set search_path=public,pg_temp as $$
  select coalesce(jsonb_agg(jsonb_build_object(
    'id', u.id, 'nombre', u.nombre, 'apellido', u.apellido, 'email', u.email, 'rol', u.rol,
    'activo', u.activo is true, 'puede_catalogo_general', u.puede_catalogo_general,
    'puede_deposito', u.puede_deposito, 'puede_cargar_fotos', u.puede_cargar_fotos, 'created_at', u.created_at,
    'clientes', (select count(*) from public.clientes c where c.preventista_id = u.id and c.activo),
    'ultimo_pedido', (select max(p.created_at) from public.pedidos p where p.preventista_id = u.id),
    'yo', u.id = auth.uid())
    order by u.activo is not true, u.rol, u.nombre), '[]'::jsonb)
  from public.usuarios u
  where public.es_administrador()
$$;

-- Datos de un usuario recién creado en el login (lo llama la función del servidor con el permiso del administrador).
create function public.usuario_registrar(p_id uuid, p_email text, p_nombre text, p_apellido text, p_rol text,
  p_catalogo boolean default false, p_deposito boolean default false, p_fotos boolean default false)
returns void language plpgsql security definer set search_path=public,pg_temp as $$
begin
  if not public.es_administrador() then raise exception 'Solo el administrador'; end if;
  if p_rol not in ('preventista', 'administrador') then raise exception 'Rol inválido'; end if;
  if p_nombre is null or length(trim(p_nombre)) not between 1 and 60 then raise exception 'Poné el nombre'; end if;
  insert into public.usuarios(id, nombre, apellido, email, rol, activo, puede_catalogo_general, puede_deposito, puede_cargar_fotos)
  values (p_id, trim(p_nombre), nullif(trim(coalesce(p_apellido, '')), ''), lower(trim(p_email)), p_rol, true,
    coalesce(p_catalogo, false), coalesce(p_deposito, false), coalesce(p_fotos, false));
end $$;

create function public.usuario_editar(p_id uuid, p_nombre text, p_apellido text,
  p_catalogo boolean, p_deposito boolean, p_fotos boolean)
returns void language plpgsql security definer set search_path=public,pg_temp as $$
begin
  if not public.es_administrador() then raise exception 'Solo el administrador'; end if;
  if p_nombre is null or length(trim(p_nombre)) not between 1 and 60 then raise exception 'Poné el nombre'; end if;
  update public.usuarios set nombre = trim(p_nombre), apellido = nullif(trim(coalesce(p_apellido, '')), ''),
    puede_catalogo_general = coalesce(p_catalogo, false), puede_deposito = coalesce(p_deposito, false),
    puede_cargar_fotos = coalesce(p_fotos, false)
  where id = p_id;
  if not found then raise exception 'Ese usuario no existe'; end if;
end $$;

-- Pasar clientes a otro usuario (preventista o administrador activo). Devuelve cuántos se movieron.
create function public.clientes_asignar(p_clientes uuid[], p_usuario uuid) returns integer
language plpgsql security definer set search_path=public,pg_temp as $$
declare n integer;
begin
  if not public.es_administrador() then raise exception 'Solo el administrador puede asignar clientes'; end if;
  if not exists(select 1 from public.usuarios where id = p_usuario and activo is true
      and rol in ('preventista', 'administrador')) then
    raise exception 'Elegí un preventista o administrador activo';
  end if;
  update public.clientes set preventista_id = p_usuario
  where id = any(coalesce(p_clientes, '{}')) and preventista_id is distinct from p_usuario;
  get diagnostics n = row_count;
  return n;
end $$;

-- Baja o reactivación (la función del servidor además bloquea o desbloquea el login). En la baja se pueden pasar
-- sus clientes a otro usuario. No se puede dar de baja a uno mismo ni al último administrador.
create function public.usuario_activar(p_id uuid, p_activo boolean, p_reasignar uuid default null) returns integer
language plpgsql security definer set search_path=public,pg_temp as $$
declare n integer := 0; v public.usuarios;
begin
  if not public.es_administrador() then raise exception 'Solo el administrador'; end if;
  select * into v from public.usuarios where id = p_id for update;
  if not found then raise exception 'Ese usuario no existe'; end if;
  if not p_activo then
    if p_id = auth.uid() then raise exception 'No podés darte de baja a vos mismo'; end if;
    if v.rol = 'administrador' and (select count(*) from public.usuarios where rol = 'administrador' and activo
        and id <> p_id) = 0 then
      raise exception 'No se puede dar de baja al último administrador';
    end if;
    if p_reasignar is not null then
      if p_reasignar = p_id then raise exception 'Elegí a otro usuario para sus clientes'; end if;
      n := public.clientes_asignar(array(select id from public.clientes where preventista_id = p_id), p_reasignar);
    end if;
  end if;
  update public.usuarios set activo = p_activo where id = p_id;
  return n;
end $$;

do $$
declare f text;
begin
  foreach f in array array['mi_usuario_activo()', 'usuarios_listar()',
    'usuario_registrar(uuid,text,text,text,text,boolean,boolean,boolean)',
    'usuario_editar(uuid,text,text,boolean,boolean,boolean)', 'clientes_asignar(uuid[],uuid)',
    'usuario_activar(uuid,boolean,uuid)'] loop
    execute format('revoke all on function public.%s from public, anon', f);
    execute format('grant execute on function public.%s to authenticated', f);
  end loop;
end $$;
