// Usuarios desde la app (1.23.0): alta, baja (bloquea el login), reactivar y cambiar contraseña.
// Solo el administrador activo, y confirmando SU contraseña en cada operación (así un teléfono o una PC con la
// sesión abierta no alcanza). La app solo muestra esta pantalla en Windows.
// La parte de la base (tabla usuarios, pasar clientes) la hacen funciones SQL con el permiso del administrador;
// acá solo se usa la clave secreta para el login (crear, bloquear, desbloquear, contraseña).
import { createClient } from "@supabase/supabase-js";

const url = Deno.env.get("SUPABASE_URL")!;
const anonKey = Deno.env.get("SUPABASE_ANON_KEY")!;
const serviceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!;

const cors = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
};

function respuesta(cuerpo: Record<string, unknown>, estado = 200): Response {
  return new Response(JSON.stringify(cuerpo), {
    status: estado,
    headers: { ...cors, "Content-Type": "application/json" },
  });
}

const error = (mensaje: string, estado = 400) => respuesta({ error: mensaje }, estado);

// Bloqueado por 100 años: el login deja de servir y no se puede renovar la sesión.
const BLOQUEO = "876000h";

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
  if (req.method !== "POST") return error("Método no permitido", 405);

  const autorizacion = req.headers.get("Authorization") ?? "";
  if (!autorizacion.startsWith("Bearer ")) return error("Falta iniciar sesión", 401);

  // Cliente con el permiso de quien llama (para las funciones SQL) y cliente con la clave secreta (login).
  const comoUsuario = createClient(url, anonKey, {
    global: { headers: { Authorization: autorizacion } },
    auth: { persistSession: false, autoRefreshToken: false },
  });
  const admin = createClient(url, serviceKey, { auth: { persistSession: false, autoRefreshToken: false } });

  let datos: Record<string, unknown>;
  try {
    datos = await req.json();
  } catch {
    return error("Pedido inválido");
  }
  const accion = String(datos.accion ?? "");
  const texto = (k: string) => (typeof datos[k] === "string" ? (datos[k] as string).trim() : "");

  // 1) Quién llama: administrador activo.
  const { data: quien, error: errQuien } = await comoUsuario.auth.getUser(autorizacion.slice(7));
  if (errQuien || !quien?.user) return error("Sesión vencida: volvé a iniciar sesión", 401);
  const { data: yo } = await admin.from("usuarios").select("id, email, rol, activo").eq("id", quien.user.id)
    .maybeSingle();
  if (!yo || yo.rol !== "administrador" || yo.activo !== true) return error("Solo el administrador", 403);

  // 2) Su contraseña, en cada operación.
  const confirmacion = typeof datos.confirmacion === "string" ? datos.confirmacion : "";
  if (!confirmacion) return error("Escribí tu contraseña para confirmar");
  const verificador = createClient(url, anonKey, { auth: { persistSession: false, autoRefreshToken: false } });
  const { error: errClave } = await verificador.auth.signInWithPassword({
    email: quien.user.email ?? yo.email,
    password: confirmacion,
  });
  if (errClave) return error("Tu contraseña no es correcta", 403);

  const id = texto("id");
  const clave = typeof datos.password === "string" ? datos.password : "";

  try {
    switch (accion) {
      case "crear": {
        const email = texto("email").toLowerCase();
        const nombre = texto("nombre");
        if (!/^[^@\s]+@[^@\s]+\.[^@\s]+$/.test(email)) return error("El email no es válido");
        if (!nombre) return error("Poné el nombre");
        if (clave.length < 8) return error("La contraseña tiene que tener al menos 8 letras o números");
        const rol = texto("rol") === "administrador" ? "administrador" : "preventista";
        const { data: creado, error: errCrear } = await admin.auth.admin.createUser({
          email,
          password: clave,
          email_confirm: true,
        });
        if (errCrear || !creado?.user) {
          const yaExiste = /already|registered|exists/i.test(errCrear?.message ?? "");
          return error(yaExiste ? "Ya hay un usuario con ese email" : `No se pudo crear el login: ${errCrear?.message}`);
        }
        const { error: errDatos } = await comoUsuario.rpc("usuario_registrar", {
          p_id: creado.user.id,
          p_email: email,
          p_nombre: nombre,
          p_apellido: texto("apellido"),
          p_rol: rol,
          p_catalogo: datos.catalogo === true,
          p_deposito: datos.deposito === true,
          p_fotos: datos.fotos === true,
        });
        if (errDatos) {
          await admin.auth.admin.deleteUser(creado.user.id); // que no quede un login sin datos
          return error(`No se pudo guardar: ${errDatos.message}`);
        }
        return respuesta({ ok: true, id: creado.user.id });
      }
      case "baja": {
        if (!id) return error("Falta el usuario");
        const reasignar = texto("reasignar") || null;
        const { data: movidos, error: errBaja } = await comoUsuario.rpc("usuario_activar", {
          p_id: id,
          p_activo: false,
          p_reasignar: reasignar,
        });
        if (errBaja) return error(errBaja.message);
        const { error: errBloqueo } = await admin.auth.admin.updateUserById(id, { ban_duration: BLOQUEO });
        if (errBloqueo) {
          return respuesta({
            ok: true,
            movidos,
            aviso: "Quedó dado de baja, pero no se pudo bloquear el login. Probá Baja de nuevo.",
          });
        }
        return respuesta({ ok: true, movidos });
      }
      case "reactivar": {
        if (!id) return error("Falta el usuario");
        const { error: errAlta } = await comoUsuario.rpc("usuario_activar", { p_id: id, p_activo: true });
        if (errAlta) return error(errAlta.message);
        const { error: errDesbloqueo } = await admin.auth.admin.updateUserById(id, { ban_duration: "none" });
        if (errDesbloqueo) return error(`Quedó activo, pero no se pudo desbloquear el login: ${errDesbloqueo.message}`);
        return respuesta({ ok: true });
      }
      case "contrasena": {
        if (!id) return error("Falta el usuario");
        if (clave.length < 8) return error("La contraseña tiene que tener al menos 8 letras o números");
        const { error: errClaveNueva } = await admin.auth.admin.updateUserById(id, { password: clave });
        if (errClaveNueva) return error(`No se pudo cambiar: ${errClaveNueva.message}`);
        return respuesta({ ok: true });
      }
      default:
        return error("Acción desconocida");
    }
  } catch (e) {
    return error(`Error inesperado: ${e instanceof Error ? e.message : String(e)}`, 500);
  }
});
