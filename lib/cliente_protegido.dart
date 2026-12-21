/// Cliente protegido (2026-10-26, diseño Argón AMARILLO→VERDE).
///
/// Regla: el entrenador ve SOLO foto y nombre de un cliente protegido.
/// Ni teléfono, ni edad, ni fechas, ni botones de acción. El dueño
/// (Jctr0602) ve y modifica todo igual que antes.
///
/// La marca viaja en el espejo local como `protegido` (1/0): la pone
/// el servidor (op `set_cliente_protegido`, solo dueño) y el pull la
/// publica en la fila de `sync_clientes`; la app NO la inventa.
///
/// La guarda REAL vive en el servidor (`sync.py`, rechazo
/// CLIENTE_PROTEGIDO). Esto de aquí es solo presentación: que la UI
/// no ofrezca lo que el servidor va a rechazar.
library;

import 'auth.dart';

/// ¿El cliente está marcado como protegido? Tolerante con el tipo
/// que traiga el espejo (int de SQLite, String del JSON, bool).
///
/// Yunque 1.36 exhaustivo (ED-05): un valor PRESENTE no reconocido
/// falla CERRADO (se trata como protegido): la marca restringe, y
/// ante la duda no se enseña. Solo la ausencia (`null`) o las
/// formas conocidas de «no» (0, '0', 'false', false) son visibles.
bool clienteEstaProtegido(Map<String, dynamic> c) {
  final v = c['protegido'];
  if (v == null) return false;
  if (v is bool) return v;
  if (v is num) {
    if (v == 1) return true;
    if (v == 0) return false;
    return true;
  }
  if (v is String) {
    final s = v.toLowerCase();
    if (s == '1' || s == 'true') return true;
    // 20×20 T4 · M12 P-01: la cadena VACÍA ya no es una
    // forma de «no» — es un valor presente no reconocido y
    // el contrato de arriba manda fallar CERRADO (la
    // cabecera de esta función lo documenta: solo null y
    // las formas conocidas de «no» son visibles). Antes
    // '' se devolvía visible contra su propio documento.
    if (s == '0' || s == 'false') return false;
    return true;
  }
  return true;
}

/// ¿La vista debe mostrarse bloqueada? Protegido Y quien mira NO es
/// el dueño. [esDueno] existe para tests (sin sesión activa); la UI
/// lo omite y se resuelve desde [AuthService].
///
/// 2026-10-26 (Protegido 2): si AuthService no puede resolverse
/// (p. ej. Supabase sin inicializar en tests), se falla CERRADO:
/// se trata como no-dueño y la vista se bloquea, en vez de reventar.
bool esVistaProtegida(Map<String, dynamic> c, {bool? esDueno}) {
  bool dueno;
  if (esDueno != null) {
    dueno = esDueno;
  } else {
    try {
      dueno = AuthService().isOwner;
    } catch (_) {
      dueno = false;
    }
  }
  return clienteEstaProtegido(c) && !dueno;
}

/// Texto que ve el entrenador al intentar modificar un protegido.
const String mensajeClienteProtegido =
    'Cliente protegido: solo el dueño puede modificarlo';

/// Banner de la ficha bloqueada (palabras de Jc).
const String bannerClienteProtegido =
    'Cliente Protegido — solo Jctr0602 puede modificar';
