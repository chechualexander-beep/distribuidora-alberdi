# 1.20.0 — Trabajar sin internet en la PC (y en el teléfono)

Motivo: dos días sin internet (cortaron los cables de la calle) y la app de Windows no abría: logo, carga larga y
"No se pudo cargar el perfil del usuario".

Causa: el permiso de entrada dura una hora. Al abrir sin internet ya estaba vencido y no se podía renovar; la
librería de Supabase cancela entonces **toda** consulta antes de salir, así que ni siquiera llegaba a la copia
guardada en el equipo. La espera larga eran los reintentos de renovación.

- **Abre siempre con los últimos datos**: si el permiso venció y no hay red (no si el servidor lo rechazó), la
  sesión se "estira" solo en memoria y las pantallas muestran lo guardado (franja naranja "Sin conexión: mostrando
  datos guardados…"). Cada 30 segundos, y apenas vuelve la conexión, se renueva sola. El nombre y el rol quedan
  guardados en el equipo, así que el inicio no depende del servidor. Si igual falla, hay botón **Reintentar**.
  Sirve también en el teléfono. Código: `lib/core/offline_session.dart`.
- **La PC prepara sola los datos sin conexión**: con internet, unos segundos después de abrir y después una vez por
  día (revisa cada hora), baja clientes, productos y precios, saldos y, para el administrador, plata y stock. En el
  inicio de la PC se lee "Listo para trabajar sin internet (datos guardados hoy 08:15)".
- **La X deja la app en la bandeja** (junto al reloj). Clic en el ícono la vuelve a mostrar; clic derecho →
  **Salir (cerrar del todo)**. Si se abre otra vez el acceso directo, aparece la que ya estaba abierta (una sola
  copia por carpeta; la de TESTING y la de producción pueden convivir). Al apagar Windows se cierra normal.
  Código nativo: `windows/runner/main.cpp` y `flutter_window.cpp`.
- **Arranca con Windows**: el paso de producción crea el acceso directo "Distribuidora Alberdi" en la carpeta de
  Inicio de Windows con `--bandeja` (arranca escondida en la bandeja, ya preparando los datos). Para sacarlo:
  Win+R → `shell:startup` → borrar el acceso directo.

Sin migraciones. Pruebas: `test/offline_session_test.dart`.

Límites: sin internet no se puede facturar en ARCA ni ver lo que nunca se abrió/preparó en ese equipo. Lo que se
guarde sin conexión (pedidos, entregas, cobros) sigue yendo a la cola de envío como antes.
