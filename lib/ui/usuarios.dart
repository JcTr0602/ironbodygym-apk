import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:uuid/uuid.dart';

import '../app_log.dart';
import '../auth.dart';
import '../errores_sync.dart';
import '../fotos.dart';
import '../localdb.dart';
import '../negocio.dart';
import '../sis_admin.dart';
import '../sync.dart';
import '../config.dart' show AppConfig;
import '../tiempo.dart' show ahoraHabana, aHabana;
import 'app_bar.dart';
import 'diseno.dart';
import 'componentes.dart';
import 'foto_elegir.dart';

/// Gestión de usuarios APK (v1.0.12, mejoras v1.0.14).
/// Lista desde sync_estado (publicada por el puente), acciones directas
/// sin escribir nombres a mano.
class UsuariosScreen extends StatefulWidget {
  const UsuariosScreen({super.key});

  @override
  State<UsuariosScreen> createState() => _UsuariosScreenState();
}

/// Validación para crear un usuario APK (1.14, M6.9): el nombre
/// se recorta (un nombre de solo espacios no vale) y la
/// contraseña exige mínimo 6 caracteres. La función valida la
/// cadena que recibe tal cual: el llamador debe pasarla ya
/// normalizada (ver normalizarPasswordNuevoUsuario y P6 1.15).
/// Devuelve el mensaje de error o null si vale. La pantalla
/// encola 'admin_usuario' solo si vale.
String? validarNuevoUsuarioApk(String nombre, String password) {
  // F2D-40: el error nombra EL campo que falla y su causa,
  // no un combinado «nombre vacío o contraseña corta».
  if (nombre.trim().isEmpty) {
    return 'El nombre de usuario no puede estar vacío.';
  }
  if (password.length < 6) {
    return 'La contraseña debe tener al menos 6 caracteres.';
  }
  return null;
}

/// SL-9 (G09-7) + P-GES-73 (1.48, F-SIS): etiqueta legible de
/// TODOS los roles de usuario APK — dueño/admin/entrenador/
/// solo lectura y «Sin clasificar» para lo desconocido —
/// nunca el id crudo que viaja en la op, y un rol raro NUNCA
/// se disfraza de «Entrenador» (antes todo lo no-admin caía
/// ahí). La fuente única es etiquetaRolCrudo (sis_admin).
String etiquetaRolUsuario(String rol) => etiquetaRolCrudo(rol);

/// 1.15 P6: la contraseña de un usuario nuevo se normaliza con
/// trim ANTES de validar, encolar y compartir: una clave de 6
/// caracteres que tras trim queda en menos debe rechazarse, y la
/// encolada/compartida debe ser exactamente la validada (antes
/// se validaba sin recortar pero se encolaba el texto crudo).
String normalizarPasswordNuevoUsuario(String crudo) => crudo.trim();

/// 1.15 P2: guard de acciones de administración de usuarios.
/// Solo el dueño ejecuta crear/administrar/foto (patrón
/// PanelPermisos: AuthService().isOwner). BLOQUEA la acción,
/// no solo oculta el botón: cada método de acción lo comprueba
/// antes de cualquier diálogo o escritura.
bool puedeEjecutarAccionesUsuarios(bool esDueno) => esDueno;

/// 1.15 P2: payload de la op `admin_usuario` para cambiar la foto
/// de un usuario. CONTRATO con el servidor: accion='cambiar_foto',
/// payload {username, foto_base64} con el base64 de los bytes
/// elegidos (comprimidos por el picker). La app NUNCA sube la
/// foto directa a Storage: la encola y el servidor la sube
/// tras validar que quien la pide es el dueño.
Map<String, dynamic> payloadCambiarFotoUsuario(
        {required String username, required List<int> bytes}) =>
    {
      'accion': 'cambiar_foto',
      'username': username,
      'foto_base64': base64Encode(bytes),
    };

/// P-GES-01 (1.48): payload de la op `admin_usuario` para las
/// acciones con nombre (bloquear, desbloquear, forzar_cierre,
/// reset_pass, eliminar y cambiar_rol). UN solo constructor:
/// antes cada flujo armaba el suyo y el de cambiar_rol nunca
/// llegaba a encolarse (ver encolarAdminUsuario).
Map<String, dynamic> payloadAdminUsuario({
  required String accion,
  required String username,
  String? rol,
  String? password,
}) {
  final p = <String, dynamic>{'accion': accion, 'username': username};
  if (password != null) p['password'] = password;
  if (rol != null) p['rol'] = rol;
  return p;
}

/// P-GES-01 (1.48): encola la op `admin_usuario` de una acción
/// con nombre. Es la costura que usa _accionFlujo: el test de
/// la pieza la llama tal cual y comprueba la op en la cola.
/// 20×20 T4 · S08-116: devuelve el op_uuid de la op encolada
/// — quien comparte credenciales lo necesita para comprobar
/// la confirmación del servidor sobre ESTA op.
Future<String> encolarAdminUsuario({
  required String accion,
  required String username,
  String? rol,
  String? password,
}) async {
  final opUuid = const Uuid().v4();
  await LocalDb.instance.queueOp(
    opUuid: opUuid,
    tipo: 'admin_usuario',
    payload: payloadAdminUsuario(
        accion: accion, username: username, rol: rol, password: password),
  );
  return opUuid;
}

/// P-GES-01 (1.48): autoprotección EN LA CAPA DE ACCIÓN — el
/// dueño no puede bloquearse, eliminarse, degradarse ni cerrar
/// su propia sesión a distancia: se quedaría fuera de la única
/// cuenta que puede deshacerlo. La comparación ignora
/// mayúsculas y espacios (los usernames se normalizan así en
/// el servidor).
bool accionAdminUsuarioAutoprotegida({
  required String accion,
  required String objetivo,
  required String usuarioActual,
}) {
  const protegidas = {'bloquear', 'eliminar', 'cambiar_rol', 'forzar_cierre'};
  if (!protegidas.contains(accion)) return false;
  final o = objetivo.trim().toLowerCase();
  final a = usuarioActual.trim().toLowerCase();
  return o.isNotEmpty && o == a;
}

class _UsuariosScreenState extends State<UsuariosScreen> {
  List<Map<String, dynamic>> _usuarios = [];
  bool _cargando = true;
  // 1.44 (GES-12): bandera de pantalla para las acciones
  // de usuarios — ninguna la tenía y un doble toque
  // encolaba la misma orden de administración dos veces.
  bool _actuando = false;

  /// Envoltorio de vuelo único de las acciones (GES-12).
  Future<void> _conGuardaUsuarios(Future<void> Function() flujo) async {
    if (_actuando) return;
    _actuando = true;
    try {
      await flujo();
    } catch (e) {
      // A10-17·h (SOL): red de la guarda — un fallo no
      // capturado por el flujo concreto ya no sube mudo a
      // los llamadores void: bitácora + aviso. Los flujos
      // con captura propia (foto) no llegan aquí.
      AppLog.error('usuarios', 'flujo_usuarios_fallo', d: '$e');
      if (mounted) {
        mostrarSnack(context,
            'No se pudo completar la operación. Inténtalo de nuevo.',
            significado: SignificadoChip.error);
      }
    } finally {
      _actuando = false;
    }
  }
  // 1.25 T119 (F3-22): buscador (como el de Invitados) y marca
  // de frescura cuando el pull falla y la lista sale de la
  // caché: antes un fallo de red dejaba la lista vieja en
  // pantalla sin ningún aviso.
  final _busquedaCtrl = TextEditingController();
  String _filtro = '';
  bool _pullFallo = false;
  // A10-26·h (SOL): generación de carga, como el _genCarga
  // de la pestaña Clientes de Control de Acceso: una carga
  // superada por otra más reciente ya no pinta ni sigue.
  int _genCarga = 0;
  // (136-802) fallo de la lectura local: no se pinta como
  // lista vacía sana.
  String? _errorCarga;
  DateTime? _ultimoPull;

  @override
  void dispose() {
    _busquedaCtrl.dispose();
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    // 1.39 G8-09 (consolidado nº33): guarda de rol ANTES de
    // cargar — la pantalla es solo del dueño (el build la
    // oculta, pero la carga ya había leído cuentas,
    // dispositivos y accesos de todo el staff).
    if (AuthService().isOwner) {
      _cargar();
    } else {
      _cargando = false;
    }
  }

  Future<void> _cargar() async {
    final gen = ++_genCarga;
    if (!mounted) return;
    setState(() => _cargando = true);
    // Yunque de App 1.31 (C4-1 + C2-2): PINTAR LO LOCAL
    // PRIMERO. Antes el pull corría antes de pintar la meta
    // local y la pantalla esperaba la bajada entera (con una
    // fila sucia del espejo además moría en spinner: las
    // lecturas locales iban sin red — C2-2). Ahora: la lista
    // guardada se pinta al momento y el pull refresca tras
    // ella, conservando la marca de frescura F3-22.
    var pullFallo = false;
    try {
      await _leerLocal(gen: gen);
    } catch (e) {
      AppLog.error('usuarios', 'lectura_local_fallo', d: '$e');
      // (136-802) la lectura local falló: error con reintento.
      if (mounted && gen == _genCarga) {
        setState(() => _errorCarga = mensajeErrorAmable(e));
      }
      _pintar(const [], pullFallo: _pullFallo || pullFallo, gen: gen);
      return;
    }
    if (!mounted || gen != _genCarga) return;
    try {
      await SyncEngine.instance.pull();
    } catch (_) {
      pullFallo = true;
    }
    if (!mounted || gen != _genCarga) return;
    try {
      await _leerLocal(pullFallo: pullFallo, gen: gen);
    } catch (e) {
      // El pull puede haber actualizado la meta; si releer
      // falla, se CONSERVA lo ya pintado y queda bitácora.
      AppLog.error('usuarios', 'relectura_fallo', d: '$e');
      _pintar(_usuarios, pullFallo: pullFallo, gen: gen);
    }
  }

  /// Lee la lista guardada en la meta y la pinta (con la
  /// marca de frescura del pull que corresponda).
  Future<void> _leerLocal({bool? pullFallo, required int gen}) async {
    final tsPull = await LocalDb.instance.getMeta('ultimo_pull_ts');
    final ultimoPull = tsPull == null ? null : DateTime.tryParse(tsPull);
    final raw = await LocalDb.instance.getMeta('usuarios_apk');
    // P-GES-73: caché local ESTRICTA (todo o error declarado):
    // un JSON corrupto ya NO se traga devolviendo una lista
    // vacía sana — parsearUsuariosCacheEstricto lanza y
    // _cargar pinta el error con reintento.
    final lista = parsearUsuariosCacheEstricto(raw);
    // P-GES-73: pendientes marcados hasta verse aplicados —
    // usernames con op admin_usuario viva en la cola.
    try {
      final ops = await LocalDb.instance.pendingOps();
      final pendientes = usuariosPendientesDeAplicar(ops);
      for (final u in lista) {
        if (pendientes.contains('${u['username'] ?? ''}'.toLowerCase())) {
          u['pendiente_sync'] = true;
        }
      }
    } catch (e) {
      AppLog.error('usuarios', 'pendientes_fallo', d: '$e');
    }
    lista.sort((a, b) => '${a['username']}'.compareTo('${b['username']}'));
    _pintar(lista,
        pullFallo: pullFallo ?? _pullFallo, ultimoPull: ultimoPull, gen: gen);
  }

  void _pintar(List<Map<String, dynamic>> lista,
      {required bool pullFallo, DateTime? ultimoPull, required int gen}) {
    if (!mounted || gen != _genCarga) return;
    setState(() {
      _usuarios = lista;
      _cargando = false;
      _pullFallo = pullFallo;
      // (136-802) una pintura con datos limpia el error; la
      // pintura vacía por fallo lo conserva (lo fijó _cargar).
      if (lista.isNotEmpty) _errorCarga = null;
      if (ultimoPull != null) _ultimoPull = ultimoPull;
    });
  }

  /// F3-22: la lista que se pinta, tras el filtro del buscador.
  List<Map<String, dynamic>> get _visibles {
    final f = _filtro.trim().toLowerCase();
    if (f.isEmpty) return _usuarios;
    return _usuarios
        .where((u) =>
            '${u['username'] ?? ''}'.toLowerCase().contains(f) ||
            '${u['nombre'] ?? ''}'.toLowerCase().contains(f))
        .toList();
  }

  /// F3-22: texto de frescura cuando la lista sale de la caché
  /// tras un pull fallido (mismo formato que Mi Día).
  String _textoFrescuraCache() {
    final ts = _ultimoPull;
    if (ts == null) return '📴 Sin conexión · datos guardados';
    final diff = ahoraHabana().difference(aHabana(ts));
    if (diff.inMinutes < 1) return '📴 Sin conexión · datos de ahora mismo';
    if (diff.inMinutes < 60) {
      return '📴 Sin conexión · datos de hace ${diff.inMinutes} min';
    }
    if (diff.inHours < 24) {
      return '📴 Sin conexión · datos de hace ${diff.inHours} h';
    }
    return '📴 Sin conexión · datos de hace ${diff.inDays} días';
  }

  // P-GES-01 (1.48): _accion YA NO se envuelve en la guarda.
  // La guarda vive en UN SOLO nivel: los puntos de entrada
  // (_cambiarRol, _cambiarFoto, _crear y el menú de la fila).
  // Antes _cambiarRolFlujo —que ya corre dentro de la guarda—
  // llamaba a _accion, la guarda anidada veía _actuando=true y
  // retornaba EN SILENCIO: cambiar el rol no encolaba nada y
  // degradar a un admin no surtía efecto aunque el dueño
  // hubiera confirmado el diálogo.
  Future<void> _accion(
          String username, String accion, String titulo,
          {String? rol}) =>
      _accionFlujo(username, accion, titulo, rol: rol);

  Future<void> _accionFlujo(
      String username, String accion, String titulo,
      {String? rol}) async {
    // 1.15 P2: guard de acción (no solo de botón): sin dueño,
    // nada se encola ni se dialoga.
    if (!puedeEjecutarAccionesUsuarios(AuthService().isOwner)) {
      if (!mounted) return;
      mostrarSnack(context, 'Solo el dueño puede gestionar usuarios.', significado: SignificadoChip.alerta);
      return;
    }
    // P-GES-01 (1.48): autoprotección en la capa de acción —
    // ninguna vía (menú, cambio de rol, futuro llamador) puede
    // bloquear/eliminar/degradar/forzar el cierre de la
    // propia cuenta del dueño.
    if (accionAdminUsuarioAutoprotegida(
        accion: accion,
        objetivo: username,
        usuarioActual: AuthService().username)) {
      if (!mounted) return;
      mostrarSnack(context,
          'No puedes aplicar «$titulo» a tu propia cuenta.',
          significado: SignificadoChip.alerta);
      return;
    }
    // P-GES-01 (1.48): bloquear, desbloquear y forzar el cierre
    // también confirman ANTES de encolar (antes solo eliminar
    // lo hacía; un toque en el menú encolaba la orden a ciegas).
    if (accion == 'bloquear' ||
        accion == 'desbloquear' ||
        accion == 'forzar_cierre') {
      final textos = {
        'bloquear': (
          'Bloquear usuario',
          '¿Bloquear a "$username"? No podrá entrar a la app '
              'en cuanto la orden se sincronice.',
          'Bloquear'
        ),
        'desbloquear': (
          'Desbloquear usuario',
          '¿Desbloquear a "$username"? Volverá a poder entrar '
              'a la app en cuanto la orden se sincronice.',
          'Desbloquear'
        ),
        'forzar_cierre': (
          'Cerrar sesión a distancia',
          '¿Cerrar la sesión de "$username" a distancia? '
              'Tendrá que volver a entrar con su contraseña '
              'en cuanto la orden se sincronice.',
          'Cerrar sesión'
        ),
      };
      final t = textos[accion]!;
      final ok = await DialogoApp.confirmar(
        context,
        titulo: t.$1,
        mensaje: t.$2,
        aceptar: t.$3,
        peligro: accion != 'desbloquear',
        icono: Icons.manage_accounts_rounded,
      );
      if (ok != true || !mounted) return;
    }
    if (accion == 'eliminar') {
      final ok = await DialogoApp.confirmar(
        context,
        titulo: 'Eliminar usuario',
        mensaje:
            // 1.39 (G-A-47): la acción solo ENCOLA la op
            // admin_usuario (+ push sin esperar): sin
            // conexión el usuario sigue activo hasta que
            // la orden suba y se aplique.
            '¿Eliminar a "$username"? Perderá acceso en cuanto la orden se sincronice.',
        aceptar: 'Eliminar',
        peligro: true,
        icono: Icons.delete_outline_rounded,
      );
      if (ok != true || !mounted) return;
    }
    String? password;
    if (accion == 'reset_pass') {
      final texto = await showDialog<String>(
        context: context,
        builder: (ctx) =>
            _DialogoNuevaContrasena(username: username),
      );
      if (texto == null || !mounted) return;
      // 1.36 H-B3 (136-851): el diálogo ya devuelve la
      // clave normalizada y validada; aquí no se recorta
      // ni se revalida (la doble regla era el defecto).
      password = texto;
    }
    // P-GES-01 (1.48): el encolado pasa por la costura única
    // encolarAdminUsuario (la misma que ejerce el test).
    // A10-17·h (SOL): con captura, como _cambiarFotoFlujo —
    // sin ella, un fallo al encolar subía sin aviso y la
    // acción parecía hecha sin estar encolada.
    String opUuid;
    try {
      opUuid = await encolarAdminUsuario(
          accion: accion, username: username, rol: rol, password: password);
    } catch (e) {
      AppLog.error('usuarios', 'encolar_admin_usuario_fallo', d: '$e');
      if (!mounted) return;
      mostrarSnack(context,
          'No se pudo encolar «$titulo» para $username: ${mensajeErrorAmable(e)}',
          significado: SignificadoChip.error);
      return;
    }
    if (!mounted) return;
    // v1.0.14: ofrecer compartir credenciales tras crear/resetear.
    // 20×20 T4 · S08-116: SOLO tras la confirmación del
    // servidor — antes se compartían con la op recién
    // encolada y el push lanzado sin esperar: si el
    // servidor rechazaba la creación, el entrenador
    // recibía unas credenciales que no funcionaban.
    final passCompartir = password;
    if ((accion == 'crear' || accion == 'reset_pass') &&
        passCompartir != null) {
      await _compartirTrasConfirmar(
          opUuid: opUuid, username: username, password: passCompartir);
      return;
    }
    // F2D-40: si va a abrirse el diálogo de credenciales,
    // el snack no se dispara justo antes (quedaba tapado
    // por el diálogo); el diálogo ya comunica el resultado.
    mostrarSnack(context, '"$titulo" encolado para $username', significado: SignificadoChip.exito);
    SyncEngine.instance.push();
  }

  /// 20×20 T4 · S08-116: empuja la cola y lee el estado de
  /// LA op de credenciales: solo con el servidor
  /// confirmándola aplicada se ofrece compartir. Rechazada
  /// o en revisión → no se comparte y se dice; aún pendiente
  /// (sin conexión) → no se comparte y se dice por qué —
  /// compartir a ciegas era entregar credenciales muertas.
  Future<void> _compartirTrasConfirmar({
    required String opUuid,
    required String username,
    required String password,
  }) async {
    await SyncEngine.instance.push();
    if (!mounted) return;
    final estado = await LocalDb.instance.estadoOp(opUuid);
    if (!mounted) return;
    if (estado == 'aplicada') {
      _compartirCredenciales(username, password);
    } else if (estado == 'rechazada' || estado == 'necesita_revision') {
      mostrarSnack(context,
          'El servidor no aplicó la operación de $username: '
          'las credenciales NO se comparten. Revisa la '
          'incidencia antes de reintentar.',
          significado: SignificadoChip.error,
          duracion: const Duration(seconds: 8));
    } else {
      mostrarSnack(context,
          'Aún sin confirmar por el servidor (¿sin conexión?): '
          'las credenciales de $username no se comparten hasta '
          'que la operación quede confirmada.',
          significado: SignificadoChip.alerta,
          duracion: const Duration(seconds: 8));
    }
  }

  /// v1.0.14: texto listo para compartir credenciales por WhatsApp.
  void _compartirCredenciales(String username, String password) {
    final texto = textoCredencialesStaff(username, password);
    showDialog<void>(
      context: context,
      builder: (ctx) => DialogoApp(
        titulo: 'Compartir credenciales',
        iconoTitulo: Icons.share_rounded,
        // F2D-40: en pantalla el texto se lee SIN los
        // asteriscos de formato de WhatsApp (esos solo
        // tienen sentido en el mensaje pegado); la copia
        // lleva el texto original con su formato.
        // 20×20 T4 · S08-123: la versión de pantalla se
        // CONSTRUYE sin asteriscos (paraPantalla) — el
        // replaceAll anterior también comía los de la
        // contraseña y la vista previa mentía.
        contenido:
            Text(textoCredencialesStaff(username, password, paraPantalla: true)),
        acciones: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cerrar'),
          ),
          BotonPrimario(
            texto: 'Copiar',
            icono: Icons.copy_rounded,
            expandido: false,
            onPressed: () async {
              // A10-22·h: esperar la copia antes de cerrar y
              // anunciar «Copiado»: sin esperar, un fallo del
              // portapapeles dejaba una confirmación falsa y
              // las credenciales no iban en ningún sitio.
              try {
                await Clipboard.setData(ClipboardData(text: texto));
              } catch (_) {
                if (ctx.mounted) {
                  mostrarSnack(context, 'No se pudo copiar.',
                      significado: SignificadoChip.error);
                }
                return;
              }
              if (!ctx.mounted) return;
              Navigator.pop(ctx);
              mostrarSnack(context, 'Copiado, pégalo en WhatsApp');
            },
          ),
        ],
      ),
    );
  }

  /// v1.0.14: historial de accesos del usuario.
  void _verHistorial(Map<String, dynamic> u) {
    final username = '${u['username'] ?? '?'}';
    final accesos = (u['accesos'] as List?)?.cast<String>() ?? [];
    showDialog<void>(
      context: context,
      builder: (ctx) => DialogoApp(
        titulo: 'Accesos de $username',
        iconoTitulo: Icons.history_rounded,
        contenido: ConstrainedBox(
          // F2D-40: tope de altura, no altura fija — con dos
          // accesos no queda un hueco muerto de 380 dp.
          constraints: const BoxConstraints(maxHeight: 380),
          child: SizedBox(
          width: double.maxFinite,
          child: accesos.isEmpty
              ? const Text('Sin accesos registrados.''\n'
                  'El historial se genera con el uso de la APK.')
              : ListView.separated(
                  shrinkWrap: true,
                  itemCount: accesos.length,
                  separatorBuilder: (_, __) =>
                      const Divider(height: 1),
                  itemBuilder: (_, i) => ListTile(
                    dense: true,
                    leading: const Icon(Icons.login_rounded, size: 18),
                    title: Text(tiempoRelativo(accesos[i]),
                        style: AppTexto.cuerpo),
                    subtitle: Text(fmtFecha(accesos[i]),
                        style: AppTexto.metadato),
                  ),
                ),
          ),
        ),
        acciones: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cerrar'),
          ),
        ],
      ),
    );
  }

  /// v1.0.14: avatar con foto del usuario si existe.
  /// 1.34 Campo 2 (P-4): la resolución vive en el State de
  /// _AvatarUsuario, no en un futuro creado en el build.
  Widget _avatar(String username, bool bloqueado, bool esAdmin) =>
      _AvatarUsuario(
          username: username,
          bloqueado: bloqueado,
          esAdmin: esAdmin,
          // A10-27·h: el sello del último pull — cuando un
          // pull nuevo aterriza, el avatar re-resuelve su
          // foto contra la caché.
          selloPull: _ultimoPull);

  /// v1.0.14: foto del entrenador (1.15 P2: ya NO sube directa
  /// a Storage). Se encola la op `admin_usuario` con
  /// accion='cambiar_foto' y el base64 de la imagen elegida; el
  /// servidor valida al dueño y sube la foto. Una foto encolada
  /// sin conexión NO aparenta estar subida: el aviso dice
  /// «encolada», no «actualizada», y no se invalida la caché
  /// ni se repinta el avatar hasta que el pull la confirme.
  Future<void> _cambiarFoto(String username) =>
      _conGuardaUsuarios(() => _cambiarFotoFlujo(username));

  Future<void> _cambiarFotoFlujo(String username) async {
    // 1.15 P2: guard de acción.
    if (!puedeEjecutarAccionesUsuarios(AuthService().isOwner)) {
      if (!mounted) return;
      mostrarSnack(context, 'Solo el dueño puede gestionar usuarios.', significado: SignificadoChip.alerta);
      return;
    }
    // Cierre §17 (×10): por la vía segura de la casa
    // (foto_elegir.dart) — try/catch con aviso, recuperación
    // con retrieveLostData y guarda anti-doble-toque. El
    // pickImage vivía fuera del try que cubre el resto.
    final img = await elegirFotoSegura(
      context,
      origen: ImageSource.gallery,
      maxWidth: 800,
      maxHeight: 800,
      imageQuality: 75, // Gemini: compresión obligatoria para Cuba
    );
    if (img == null || !mounted) return;
    try {
      final bytes = await File(img.path).readAsBytes();
      await LocalDb.instance.queueOp(
        opUuid: const Uuid().v4(),
        tipo: 'admin_usuario',
        payload: payloadCambiarFotoUsuario(
            username: username, bytes: bytes),
      );
      if (!mounted) return;
      mostrarSnack(context, 'Foto encolada (se sincronizará)', significado: SignificadoChip.exito);
      SyncEngine.instance.push();
    } catch (e) {
      if (!mounted) return;
      mostrarSnack(context, 'No se pudo guardar la foto para subirla: ${mensajeErrorAmable(e)}', significado: SignificadoChip.error);
    }
  }

  /// v1.0.14: cambiar rol desde la lista.
  Future<void> _cambiarRol(String username, String rolActual) =>
      _conGuardaUsuarios(() => _cambiarRolFlujo(username, rolActual));

  Future<void> _cambiarRolFlujo(
      String username, String rolActual) async {
    // 1.15 P2: guard de acción.
    if (!puedeEjecutarAccionesUsuarios(AuthService().isOwner)) {
      if (!mounted) return;
      mostrarSnack(context, 'Solo el dueño puede gestionar usuarios.', significado: SignificadoChip.alerta);
      return;
    }
    final nuevoRol =
        rolActual == 'admin' ? 'entrenador' : 'admin';
    final ok = await DialogoApp.confirmar(
      context,
      titulo: 'Cambiar rol',
      // SL-9 (G09-7): el confirmador habla con las etiquetas
      // de la casa, no con los ids crudos de la op.
      mensaje:
          '"$username" pasará de "${etiquetaRolUsuario(rolActual)}" '
          'a "${etiquetaRolUsuario(nuevoRol)}".\n\n'
          '${nuevoRol == 'admin' ? 'Tendrá acceso a Administración, finanzas y auditoría.' : 'Solo verá las funciones de entrenador.'}',
      aceptar: 'Cambiar a ${etiquetaRolUsuario(nuevoRol)}',
      icono: Icons.manage_accounts_rounded,
    );
    if (ok == true && mounted) {
      await _accion(username, 'cambiar_rol', 'Cambiar rol', rol: nuevoRol);
      _cargar();
    }
  }

  Future<void> _crear() => _conGuardaUsuarios(_crearFlujo);

  Future<void> _crearFlujo() async {
    // 1.15 P2: guard de acción.
    if (!puedeEjecutarAccionesUsuarios(AuthService().isOwner)) {
      if (!mounted) return;
      mostrarSnack(context, 'Solo el dueño puede gestionar usuarios.', significado: SignificadoChip.alerta);
      return;
    }
    final datos =
        await showDialog<({String nombre, String pass})>(
      context: context,
      builder: (ctx) => const _DialogoCrearUsuario(),
    );
    if (datos == null || !mounted) return;
    final nombre = datos.nombre.trim();
    // 1.15 P6: la contraseña se recorta ANTES de validar, encolar
    // y compartir: la validada, la encolada y la compartida son
    // la MISMA cadena normalizada.
    final pass = normalizarPasswordNuevoUsuario(datos.pass);
    // 1.14 (M6.9): la regla vive en validarNuevoUsuarioApk.
    final error = validarNuevoUsuarioApk(nombre, pass);
    if (error != null) {
      mostrarSnack(context, error, significado: SignificadoChip.error);
      return;
    }
    // A10-17·h (SOL): el encolado de la creación también
    // va capturado, como el de la foto — sin captura, un
    // fallo dejaba creer que el usuario quedó creado.
    final opUuid = const Uuid().v4();
    try {
      await LocalDb.instance.queueOp(
        opUuid: opUuid,
        tipo: 'admin_usuario',
        payload: {'accion': 'crear', 'username': nombre, 'password': pass},
      );
    } catch (e) {
      AppLog.error('usuarios', 'encolar_crear_usuario_fallo', d: '$e');
      if (!mounted) return;
      mostrarSnack(context,
          'No se pudo encolar la creación de $nombre: ${mensajeErrorAmable(e)}',
          significado: SignificadoChip.error);
      return;
    }
    if (!mounted) return;
    // 20×20 T4 · S08-116: compartir SOLO tras la
    // confirmación del servidor (el ayudante empuja, lee el
    // estado de esta op y comparte o explica).
    await _compartirTrasConfirmar(
        opUuid: opUuid, username: nombre, password: pass);
    if (mounted) _cargar();
  }

  @override
  Widget build(BuildContext context) {
    // 1.25 T29: guarda de VISTA, no solo de acciones (patrón
    // de la pantalla hermana PanelPermisos): un entrenador
    // podía abrir Usuarios y ver cuentas, dispositivos,
    // versiones y últimos accesos de todo el staff. La lista
    // ni se pinta sin ser dueño; las acciones ya tenían su
    // propio guard (puedeEjecutarAccionesUsuarios).
    if (!AuthService().isOwner) {
      return Scaffold(
        appBar: appBarIron( 'Usuarios APK'),
        // 1.36 H-B3 (136-852): la guarda se pinta con la
        // primitiva de vacío con candado, no un texto suelto.
        body: const EstadoVacio(
          icono: Icons.lock_rounded,
          titulo: 'Solo el dueño puede ver los usuarios.',
        ),
      );
    }
    return Scaffold(
      appBar: appBarIron(
        'Usuarios APK',
        acciones: [
          // 1.36 H-B3 (136-852): el refresco muestra su
          // estado de carga en el propio botón.
          IconButton(
            icon: _cargando
                ? const SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(strokeWidth: 2))
                : const Icon(Icons.refresh_rounded),
            tooltip: 'Actualizar',
            onPressed: _cargando ? null : _cargar,
          ),
        ],
      ),
      // 1.48 F3B-25: «Crear usuario» deja el FAB y vive en
      // barra inferior PROPIA de la pantalla (a todo ancho,
      // zona de pulgar), como manda el orden persona-primero
      // de las superficies de acceso.
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(AppEspacio.lg,
              AppEspacio.sm, AppEspacio.lg, AppEspacio.md),
          child: BotonPrimario(
            texto: 'Crear usuario',
            icono: Icons.person_add_rounded,
            onPressed: _crear,
          ),
        ),
      ),
      // 1.23 T7: cruce por tipo de estado (el vacío ya era el
      // compartido EstadoVacio).
      // 1.25 T119 (F3-22): sobre el cruce van el buscador y,
      // si el pull falló, la marca de frescura de la caché.
      body: Column(
        children: [
          if (!_cargando && _usuarios.isNotEmpty) ...[
            Padding(
              padding: const EdgeInsets.fromLTRB(AppEspacio.lg,
                  AppEspacio.md, AppEspacio.lg, AppEspacio.xs),
              // 1.36 H-B3 (136-852): el buscador usa el
              // CampoTexto del módulo, no un TextField con
              // decoración propia.
              child: CampoTexto(
                controller: _busquedaCtrl,
                hint: 'Buscar usuario…',
                icono: Icons.search_rounded,
                onChanged: (v) => setState(() => _filtro = v),
              ),
            ),
            if (_pullFallo)
              Padding(
                padding: const EdgeInsets.fromLTRB(AppEspacio.lg,
                    AppEspacio.xs, AppEspacio.lg, 0),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Text(_textoFrescuraCache(),
                      style: AppTexto.metadato),
                ),
              ),
          ],
          Expanded(
            child: CruceEstados(
        estado: _cargando
            ? 'cargando'
            : (_usuarios.isEmpty || _visibles.isEmpty)
                ? 'vacio'
                : 'contenido',
        child: _cargando
            ? const EstadoCargando(texto: 'Cargando usuarios…')
            : _errorCarga != null && _usuarios.isEmpty
                // (136-802) fallo de lectura: error, no «Sin datos».
                ? EstadoError(
                    titulo: 'No se pudieron cargar los usuarios',
                    detalle: _errorCarga,
                    onReintentar: () {
                      setState(() {
                        _errorCarga = null;
                        _cargando = true;
                      });
                      _cargar();
                    },
                  )
                : _usuarios.isEmpty
                    ? EstadoVacio(
                      icono: Icons.people_outline_rounded,
                      titulo: 'Sin datos',
                      subtitulo: 'Sincroniza para ver la lista.',
                      textoAccion: 'Actualizar',
                      onAccion: _cargar,
                    )
                : _visibles.isEmpty
                    ? EstadoVacio(
                        icono: Icons.search_off_rounded,
                        titulo: 'Nadie coincide',
                        subtitulo:
                            'Ningún usuario coincide con «$_filtro».',
                        textoAccion: 'Quitar búsqueda',
                        onAccion: () {
                          _busquedaCtrl.clear();
                          setState(() => _filtro = '');
                        },
                      )
              : RefrescoIron(
                  onRefresh: _cargar,
                  child: ListView.separated(
                    // F2D-40 → F3B-25: la barra «Crear usuario»
                    // es barra inferior del Scaffold (fuera de
                    // la lista): basta el aire normal al final.
                    padding:
                        const EdgeInsets.only(bottom: AppEspacio.lg),
                    itemCount: _visibles.length,
                    separatorBuilder: (_, __) => const Divider(height: 1),
                    itemBuilder: (ctx, i) {
                      final u = _visibles[i];
                      // F2D-40: «?» no es un nombre — sin
                      // username la fila se lee «Sin nombre».
                      final username =
                          ('${u['username'] ?? ''}'.trim().isNotEmpty)
                              ? '${u['username']}'
                              : 'Sin nombre';
                      final bloqueado = u['bloqueado'] == true;
                      // v1.0.14: tiempo relativo legible
                      final ultimoRel =
                          tiempoRelativo('${u['ultimo_acceso'] ?? ''}');
                      final dispositivo =
                          '${u['dispositivo'] ?? ''}';
                      // v1.3.3: versión de la app instalada por el usuario.
                      final appVersion = '${u['app_version'] ?? ''}';
                      // A10-28·h (SOL): el rol ausente se
                      // presenta como ausente — el
                      // `?? 'entrenador'` anterior inventaba
                      // un nivel de permiso y anulaba la
                      // etiqueta «Sin clasificar» de
                      // etiquetaRolUsuario. esAdmin no
                      // cambia (ausente ≠ admin, como antes).
                      final rol = '${u['rol'] ?? ''}';
                      final esAdmin = rol == 'admin';
                      // F3-22: el dueño se detecta por IDENTIDAD
                      // (el uid de la fila contra el uid de la
                      // sesión, vía AuthService), no por un
                      // username escrito a mano en la UI. Sin uid
                      // en la fila (cachés viejas), respaldo por
                      // la lista de dueños de la configuración.
                      final uidFila = '${u['id'] ?? ''}';
                      final miUid = AuthService().userId ?? '';
                      final esDueno = uidFila.isNotEmpty
                          ? uidFila == miUid
                          : AppConfig.ownerUsernames
                              .contains(username.toLowerCase());
                      return ListTile(
                        leading: _avatar(username, bloqueado, esAdmin),
                        // F2D-40: el título es SOLO el nombre —
                        // los chips de identidad/estado viven
                        // en el subtítulo y ya no recortan el
                        // username con su hueco permanente; y
                        // cada chip con el color de SU clase
                        // (Bloqueado = estado de error, no
                        // identidad).
                        title: Text(username,
                            overflow: TextOverflow.ellipsis),
                        subtitle: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            // 1.48 F3B-25: tras la identidad,
                            // lo URGENTE primero (bloqueo y
                            // pendiente de sincronizar abren la
                            // fila de chips); la identidad de
                            // rol va después.
                            Wrap(
                              spacing: AppEspacio.xs,
                              runSpacing: AppEspacio.xs,
                              children: [
                                // F3-22: el chip se pinta
                                // también en la fila del dueño.
                                if (bloqueado)
                                  ChipEstado.semantico(
                                    texto: 'Bloqueado',
                                    significado: SignificadoChip.error,
                                  ),
                                if (u['pendiente_sync'] == true)
                                  ChipEstado.semantico(
                                    texto: 'Pendiente de sincronizar',
                                    significado:
                                        SignificadoChip.alerta,
                                  ),
                                if (esDueno)
                                  ChipEstado.semantico(
                                    texto: 'Dueño',
                                    significado: SignificadoChip.info,
                                  )
                                else if (esAdmin)
                                  ChipEstado.semantico(
                                    texto: 'Admin',
                                    significado:
                                        SignificadoChip.neutral,
                                  ),
                              ],
                            ),
                            const SizedBox(height: AppEspacio.xs),
                            // 1.48 F3B-25: los metadatos en
                            // UNA línea, solo con el dato que
                            // existe (F2D-40: sin último
                            // acceso, ese tramo no se pinta).
                            // P-GES-73: el rol SIEMPRE con su
                            // palabra completa (también
                            // entrenador, solo lectura y sin
                            // clasificar, no solo admin/dueño).
                            Text(
                              [
                                'Rol: ${etiquetaRolUsuario(rol)}',
                                if ('${u['ultimo_acceso'] ?? ''}'
                                    .isNotEmpty)
                                  'Último acceso: $ultimoRel',
                                if (dispositivo.isNotEmpty)
                                  dispositivo,
                                // v1.3.3: versión de la app.
                                if (appVersion.isNotEmpty)
                                  'App: v$appVersion',
                              ].join(' · '),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: AppTexto.metadato.copyWith(
                                  color: AppColores.textoSecundario(
                                      context)),
                            ),
                          ],
                        ),
                        onTap: () => _verHistorial(u),
                        trailing: esDueno
                            ? null
                            : PopupMenuButton<String>(
                                // 1.48 F3B-25: la acción de la
                                // fila NOMBRA a la persona (48 dp
                                // del botón de menú de siempre).
                                tooltip: 'Acciones de $username',
                                popUpAnimationStyle: estiloAparicionMenuDe(context),
                                onSelected: (v) {
                                  if (v == 'cambiar_rol') {
                                    _cambiarRol(username, rol);
                                    return;
                                  }
                                  if (v == 'foto') {
                                    _cambiarFoto(username);
                                    return;
                                  }
                                  if (v == 'historial') {
                                    _verHistorial(u);
                                    return;
                                  }
                                  final titulos = {
                                    'bloquear': 'Bloquear',
                                    'desbloquear': 'Desbloquear',
                                    'forzar_cierre':
                                        'Cerrar sesión a distancia',
                                    'reset_pass': 'Cambiar contraseña',
                                    'eliminar': 'Eliminar',
                                  };
                                  // P-GES-01: la guarda vive AQUÍ,
                                  // en el punto de entrada del menú
                                  // (único nivel); _accion ya no la
                                  // trae puesta.
                                  _conGuardaUsuarios(() => _accion(
                                      username, v, titulos[v] ?? v));
                                },
                                itemBuilder: (ctx) => [
                                  const PopupMenuItem(
                                    value: 'cambiar_rol',
                                    child: Text(
                                        'Cambiar rol (entrenador ↔ admin)'),
                                  ),
                                  const PopupMenuItem(
                                    value: 'foto',
                                    child: Text('Cambiar foto'),
                                  ),
                                  const PopupMenuItem(
                                    value: 'historial',
                                    child: Text('Ver historial de accesos'),
                                  ),
                                  if (!bloqueado)
                                    const PopupMenuItem(
                                      value: 'bloquear',
                                      child: Text('Bloquear'),
                                    ),
                                  if (bloqueado)
                                    const PopupMenuItem(
                                      value: 'desbloquear',
                                      child: Text('Desbloquear'),
                                    ),
                                  const PopupMenuItem(
                                    value: 'forzar_cierre',
                                    child:
                                        Text('Cerrar sesión a distancia'),
                                  ),
                                  const PopupMenuItem(
                                    value: 'reset_pass',
                                    child: Text('Cambiar contraseña'),
                                  ),
                                  PopupMenuItem(
                                    value: 'eliminar',
                                    child: Text('Eliminar',
                                        style: TextStyle(
                                            color: AppColores.error)),
                                  ),
                                ],
                              ),
                      );
                    },
                  ),
                ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 1.30 (Oleada 7, clase B): diálogo «Nueva contraseña» como
/// StatefulWidget propio: posee y dispone su controlador
/// (antes se creaba en el llamador y nunca se liberaba).
/// Devuelve el texto escrito o null si se cancela.
class _DialogoNuevaContrasena extends StatefulWidget {
  final String username;
  const _DialogoNuevaContrasena({required this.username});

  @override
  State<_DialogoNuevaContrasena> createState() =>
      _DialogoNuevaContrasenaState();
}

class _DialogoNuevaContrasenaState
    extends State<_DialogoNuevaContrasena> {
  final _ctrl = TextEditingController();
  // 20×20 T4 · S08-129: confirmación de la contraseña.
  final _ctrlConfirmar = TextEditingController();
  // SL-9 (G09-12): el error vive dentro del diálogo.
  String? _error;

  @override
  void dispose() {
    _ctrl.dispose();
    _ctrlConfirmar.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return DialogoApp(
      titulo: 'Nueva contraseña para ${widget.username}',
      iconoTitulo: Icons.key_rounded,
      contenido: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          CampoTexto(
            controller: _ctrl,
            etiqueta: 'Contraseña (mín. 6)',
            obscure: true,
          ),
          const SizedBox(height: 8),
          // 20×20 T4 · S08-129: la clave se teclea DOS
          // veces y se puede ver (el ojo del CampoTexto):
          // antes era a ciegas y sin confirmación, y un
          // dedo mal puesto dejaba al entrenador fuera.
          CampoTexto(
            controller: _ctrlConfirmar,
            etiqueta: 'Confirmar contraseña',
            obscure: true,
          ),
          if (_error != null) ...[
            const SizedBox(height: 8),
            Text(_error!,
                style: AppTexto.cuerpo
                    .copyWith(color: AppColores.error)),
          ],
        ],
      ),
      acciones: [
        TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancelar')),
        ElevatedButton(
            onPressed: () {
              // SL-9 (G09-12): validar ANTES de cerrar — antes
              // el aviso salía tras el pop, en la pantalla de
              // fondo, y la contraseña tecleada se perdía.
              // 1.36 H-B3 (136-851): se valida la clave YA
              // NORMALIZADA dentro del diálogo y se devuelve
              // normalizada — antes 'abcde ' (con espacio)
              // pasaba el length sobre el texto crudo y
              // reventaba en el llamador tras recortar.
              final normalizada =
                  normalizarPasswordNuevoUsuario(_ctrl.text);
              if (normalizada.length < 6) {
                setState(() => _error =
                    'Contraseña muy corta (mín. 6 caracteres)');
                return;
              }
              // 20×20 T4 · S08-129: la confirmación manda —
              // si no coincide, el error se queda dentro y
              // lo tecleado se conserva.
              if (normalizarPasswordNuevoUsuario(
                      _ctrlConfirmar.text) !=
                  normalizada) {
                setState(() => _error =
                    'La confirmación no coincide con la contraseña.');
                return;
              }
              Navigator.pop(context, normalizada);
            },
            style: ElevatedButton.styleFrom(
              backgroundColor: AppColores.naranja,
              foregroundColor: AppColores.sobreMarca,
              shape: RoundedRectangleBorder(
                borderRadius:
                    BorderRadius.circular(AppRadio.md),
              ),
            ),
            child: const Text('Cambiar')),
      ],
    );
  }
}

/// 1.30 (Oleada 7, clase B): diálogo «Crear usuario APK»
/// como StatefulWidget propio: posee y dispone sus
/// controladores (antes se creaban en el llamador y nunca
/// se liberaban). Devuelve nombre y contraseña escritos o
/// null si se cancela.
class _DialogoCrearUsuario extends StatefulWidget {
  const _DialogoCrearUsuario();

  @override
  State<_DialogoCrearUsuario> createState() =>
      _DialogoCrearUsuarioState();
}

class _DialogoCrearUsuarioState extends State<_DialogoCrearUsuario> {
  final _nombreCtrl = TextEditingController();
  final _passCtrl = TextEditingController();
  // 20×20 T4 · S08-129: confirmación de la contraseña.
  final _pass2Ctrl = TextEditingController();
  // SL-9 (G09-12): el error vive dentro del diálogo.
  String? _error;

  @override
  void dispose() {
    _nombreCtrl.dispose();
    _passCtrl.dispose();
    _pass2Ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return DialogoApp(
      titulo: 'Crear usuario APK',
      iconoTitulo: Icons.person_add_rounded,
      contenido: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          CampoTexto(
              controller: _nombreCtrl,
              etiqueta: 'Nombre de usuario'),
          const SizedBox(height: 8),
          CampoTexto(
              controller: _passCtrl,
              etiqueta: 'Contraseña (mín. 6)',
              obscure: true),
          const SizedBox(height: 8),
          // 20×20 T4 · S08-129: confirmación, como en el
          // diálogo de nueva contraseña.
          CampoTexto(
              controller: _pass2Ctrl,
              etiqueta: 'Confirmar contraseña',
              obscure: true),
          if (_error != null) ...[
            const SizedBox(height: 8),
            Text(_error!,
                style: AppTexto.cuerpo
                    .copyWith(color: AppColores.error)),
          ],
        ],
      ),
      acciones: [
        TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancelar')),
        ElevatedButton(
            onPressed: () {
              // SL-9 (G09-12): la misma validación del llamador
              // (validarNuevoUsuarioApk sobre la contraseña ya
              // normalizada, P6) pero ANTES de cerrar: si falla,
              // el error se pinta dentro y lo tecleado se
              // conserva; antes salía tras el pop y se perdía.
              final passNormalizada =
                  normalizarPasswordNuevoUsuario(_passCtrl.text);
              final error = validarNuevoUsuarioApk(
                  _nombreCtrl.text, passNormalizada);
              if (error != null) {
                setState(() => _error = error);
                return;
              }
              // 20×20 T4 · S08-129: la confirmación manda.
              if (normalizarPasswordNuevoUsuario(_pass2Ctrl.text) !=
                  passNormalizada) {
                setState(() => _error =
                    'La confirmación no coincide con la contraseña.');
                return;
              }
              // 20×20 T4 · S08-128: se devuelve LO VALIDADO
              // (nombre recortado y contraseña normalizada),
              // no el texto crudo de los campos — el
              // llamador ya normalizaba por su cuenta, pero
              // el contrato del diálogo era mentira.
              Navigator.pop(context,
                  (nombre: _nombreCtrl.text.trim(), pass: passNormalizada));
            },
            style: ElevatedButton.styleFrom(
              backgroundColor: AppColores.naranja,
              foregroundColor: AppColores.sobreMarca,
              shape: RoundedRectangleBorder(
                borderRadius:
                    BorderRadius.circular(AppRadio.md),
              ),
            ),
            child: const Text('Crear')),
      ],
    );
  }
}

/// v1.0.14: texto de credenciales del staff listo para
/// compartir. Yunque 2.34 (G-2): cierra con la línea de
/// mensaje automático de la regla de Jc (2026-11-01), como
/// ya hacía el mensaje del PIN (C6-4) — este era el único
/// mensaje compuesto por la app que no la llevaba. PURO.
///
/// 20×20 T4 · S08-123: con [paraPantalla] el texto sale SIN
/// los asteriscos de formato de WhatsApp — construido así,
/// no quitándolos del texto compuesto: el replaceAll('*')
/// de la vista previa también borraba los asteriscos DE LA
/// PROPIA contraseña y la enseñaba cambiada.
String textoCredencialesStaff(String username, String password,
    {bool paraPantalla = false}) {
  final m = paraPantalla ? '' : '*';
  return '''🏋️ ${m}Iron Body Gym$m

Hola $username, estas son tus credenciales para la app del gym:

👤 ${m}Usuario:$m $username
🔑 ${m}Contraseña:$m $password

📲 Descarga la APK e inicia sesión con estos datos.
⚠️ No compartas tu contraseña con nadie.$lineaMensajeAutomatico''';
}

/// 1.34 Campo 2 (P-4): avatar de la lista de usuarios con
/// su foto si existe. El futuro de caché se crea en el
/// State (una vez por username), no dentro del build de
/// la fila; la decodificación va acotada (P-1).
class _AvatarUsuario extends StatefulWidget {
  final String username;
  final bool bloqueado;
  final bool esAdmin;

  /// A10-27·h: sello del último pull de la pantalla; un
  /// sello NUEVO re-resuelve la foto (el pull es quien
  /// indica que pudo cambiar: versión/fecha del archivo).
  final DateTime? selloPull;
  const _AvatarUsuario(
      {required this.username,
      required this.bloqueado,
      required this.esAdmin,
      this.selloPull});

  @override
  State<_AvatarUsuario> createState() => _AvatarUsuarioState();
}

class _AvatarUsuarioState extends State<_AvatarUsuario> {
  late Future<File?> _futura;

  /// A10-27·h: la fecha de cambio conocida del archivo en
  /// caché; si un pull trae otra, la imagen en memoria de
  /// Flutter se expulsa y se pinta la nueva.
  DateTime? _fechaConocida;

  String get _rutaFoto =>
      'usuarios/${widget.username.toLowerCase()}.jpg';

  Future<File?> _resolver() async {
    final f = await FotoCache.instance.enCache(_rutaFoto);
    if (f != null) {
      final fecha = await FotoCache.instance.fechaCambioEnCache(_rutaFoto);
      if (_fechaConocida != null && fecha != null && fecha != _fechaConocida) {
        await FileImage(f).evict();
      }
      _fechaConocida = fecha;
    }
    return f;
  }

  @override
  void initState() {
    super.initState();
    _futura = _resolver();
  }

  @override
  void didUpdateWidget(_AvatarUsuario old) {
    super.didUpdateWidget(old);
    // A10-27·h: username nuevo O pull nuevo (sello distinto)
    // re-resuelven; sin pull nuevo la foto en caché se
    // conserva sin tocar red.
    if (old.username != widget.username ||
        old.selloPull != widget.selloPull) {
      _futura = _resolver();
    }
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<File?>(
      future: _futura,
      builder: (ctx, snap) {
        final file = snap.data;
        if (file != null) {
          return CircleAvatar(
            backgroundImage: providerFotoAcotada(FileImage(file),
                ancho:
                    (80 * MediaQuery.devicePixelRatioOf(ctx)).round()),
            backgroundColor: AppColores.borde(ctx),
          );
        }
        final username = widget.username;
        return CircleAvatar(
          backgroundColor: widget.bloqueado
              ? AppColores.error.withValues(alpha: 0.15)
              : widget.esAdmin
                  ? AppColores.info.withValues(alpha: 0.15)
                  : AppColores.exito.withValues(alpha: 0.15),
          child: Text(
            username.isNotEmpty ? username[0].toUpperCase() : '?',
            style: TextStyle(
              color: widget.bloqueado
                  ? AppColores.error
                  : widget.esAdmin
                      ? AppColores.info
                      : AppColores.exito,
              fontWeight: FontWeight.bold,
            ),
          ),
        );
      },
    );
  }
}
