import 'auth.dart';

/// Sistema de permisos por acción (v1.0.12).
///
/// Roles:
/// - Dueño: control total (Jc).
/// - Administrador: casi todo, sin gestión de usuarios ni borrado definitivo.
/// - Entrenador: operación diaria (cobrar, inscribir, listas).
///
/// 1.15 P7 (LEGACY): esta clase está DEPRECADA. NO es la autoridad
/// de permisos de operaciones: los permisos granulares vivos viven
/// en [PermisosEntrenador] (lib/permisos_entrenador.dart, desde el
/// JSONB del servidor) y los candados de visibilidad en
/// lib/permisos_visibilidad.dart. A10-30·a (1.50): las dos
/// pantallas que la importaban (detalle_suplemento, venta_
/// suplemento) migraron su esDueno a AuthService.isOwner y
/// los getters muertos (esEntrenador, cobrar, inscribir) se
/// borraron; la clase queda sin consumidores en lib/ — no
/// añadirle claves nuevas ni usarla para decidir si una
/// operación está permitida.
@Deprecated(
    'Legacy: no es autoridad de permisos de operaciones. '
    'Usa PermisosEntrenador (granulares) o los candados de '
    'permisos_visibilidad.dart.')
class Permisos {
  final AuthService _auth = AuthService();

  bool get esDueno => _auth.isOwner;
  bool get esAdmin => _auth.isAdmin;
  // A10-30·a (1.50): esEntrenador (=> !esAdmin, fail-open
  // latente) se BORRA: no tenía llamadores en lib/ y su
  // regla era falsa para el dueño. Las pantallas que
  // consumían esDueno migraron a AuthService.isOwner.

  /// Ver finanzas: dashboard, flujo de caja, cuentas por cobrar.
  bool get verFinanzas => esAdmin;

  /// Gestionar usuarios APK.
  bool get gestionarUsuarios => esDueno;

  /// Borrado definitivo en papelera.
  bool get borradoDefinitivo => esDueno;

  /// Cambiar precios y ajustes del sistema.
  bool get cambiarPrecios => esDueno;

  /// Ver auditoría completa.
  bool get verAuditoria => esAdmin;

  /// Exportar datos a Excel.
  /// Argón Acceso #10: la regla vigente es «exportar la
  /// BD/respaldo: SOLO el dueño»; esAdmin abría la puerta a
  /// administradores no-dueños.
  bool get exportarDatos => esDueno;

  /// Ver lista de congelados.
  bool get verCongelados => esAdmin;

  /// Editar cualquier cliente (entrenador solo los que inscribió).
  bool get editarClientes => esAdmin;

  // A10-30·a (1.50): cobrar/inscribir (=> true para todos,
  // fail-open latente sin llamadores en lib/) se BORRAN:
  // el permiso real de cobrar/inscribir vive en
  // PermisosEntrenador, no en esta clase legacy.

  /// Ver sección Administración.
  bool get verAdministracion => esAdmin;
}
