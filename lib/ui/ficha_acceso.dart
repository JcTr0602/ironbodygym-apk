// lib/ui/ficha_acceso.dart
// v1.4.0 Paso 2 (Control de Acceso, propuesta 32): ficha completa del
// acceso de un cliente a la app: datos, historial de ingresos,
// auditoría y acciones de seguridad.
// Regla de Argón: el PIN actual NUNCA se ve; "reenviar credenciales"
// genera un PIN temporal nuevo (resetear_pin_cliente) y lo comparte.
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../acceso_app_cache.dart';
import '../auth.dart';
import '../negocio.dart' show tiempoRelativo;
import '../tiempo.dart' show aHabana;
import 'acciones_acceso.dart';
import 'app_bar.dart';
import 'diseno.dart';
import 'ficha.dart';
import 'ficha_secciones.dart' show FilaInfoFicha;
import 'foto_personal_ficha.dart';
import 'componentes.dart';
import '../errores_sync.dart';
import '../app_log.dart';

/// SL-2 G03-12: etiquetas de las acciones de auditoría de
/// acceso CONOCIDAS. Una clave nueva del servidor (la que
/// añada mañana) NO se pinta cruda: [etiquetaAccionAcceso]
/// cae a «Acción registrada».
const Map<String, String> kEtiquetasAccionAcceso = {
  'resetear_pin': 'PIN reseteado',
  'bloquear': 'Bloqueo',
  'desbloquear': 'Desbloqueo',
  'revocar': 'Acceso revocado',
  'reactivar': 'Acceso reactivado',
  'forzar_cambio_pin': 'Cambio de PIN forzado',
  'cerrar_sesion': 'Sesión cerrada',
  'cambiar_telefono': 'Teléfono cambiado',
  'generar_acceso': 'Acceso generado',
  'auto_activacion': 'Auto-activación del cliente',
};

/// SL-2 G03-12: traductor de la clave de acción de la
/// auditoría de acceso, con rama por defecto genérica.
String etiquetaAccionAcceso(Object? accion) =>
    kEtiquetasAccionAcceso['$accion'] ?? 'Acción registrada';

class FichaAccesoScreen extends StatefulWidget {
  final int clienteId;

  /// 1.39 (Argón M2-13): el origen manda en el botón de
  /// volver. Con true, debajo en la pila hay una ficha de
  /// ESTE cliente y «Volver a la ficha del cliente» hace
  /// pop. Con false (Control de Acceso, el único llamador
  /// hoy), debajo hay una LISTA: el botón dice «Ir a la
  /// ficha del cliente» y NAVEGA a ella — antes el rótulo
  /// prometía la ficha y el pop devolvía a la lista.
  final bool desdeFicha;

  const FichaAccesoScreen(
      {super.key, required this.clienteId, this.desdeFicha = false});

  @override
  State<FichaAccesoScreen> createState() => _FichaAccesoScreenState();
}

class _FichaAccesoScreenState extends State<FichaAccesoScreen> {
  bool _cargando = true;
  bool _ocupado = false;
  Map<String, dynamic>? _acceso;
  // 1.50 (A6b-23): historial y auditoría se guardan YA
  // sanitizados (solo mapas): un elemento no-Mapa de la RPC
  // ya no tumba la pantalla en build con un cast.
  List<Map<String, dynamic>> _historial = [];
  List<Map<String, dynamic>> _auditoria = [];

  /// 1.50 (A6b-23): filtra una lista cruda de la RPC a mapas,
  /// registrando los elementos descartados.
  List<Map<String, dynamic>> _listaMapasSanitizada(
      dynamic cruda, String nombre) {
    if (cruda is! List) return [];
    final out = <Map<String, dynamic>>[];
    var descartados = 0;
    for (final e in cruda) {
      if (e is Map) {
        out.add(Map<String, dynamic>.from(e));
      } else {
        descartados++;
      }
    }
    if (descartados > 0) {
      AppLog.error('ficha_acceso', 'lista_sanitizada',
          d: '$nombre: $descartados elementos no-Mapa descartados');
    }
    return out;
  }
  // 1.28 (M4-A14): lo pintado viene del caché de accesos
  // (la RPC aún no volvió o falló sin red).
  bool _desdeCache = false;

  // 1.50 (A6b-21): generación entre cargas solapadas — dos
  // _cargar en vuelo pueden resolverse fuera de orden y la
  // antigua NO debe pisar a la nueva (solo se miraba mounted).
  int _cargaGen = 0;

  /// Mapa con la forma que consume _seccionDatos, desde el
  /// modelo del caché de accesos.
  Map<String, dynamic> _mapaDesdeCache(AccesoCliente a) => {
        'nombre': a.nombre,
        'telefono': a.telefono,
        'activo': a.activo,
        'revocado': a.revocado,
        'esta_bloqueado': a.estaBloqueado,
        'bloqueo_manual_vigente': a.bloqueoManualVigente,
        'ultimo_acceso_en': a.ultimoAccesoEn?.toIso8601String(),
        'total_accesos': a.totalAccesos,
        'ultimo_dispositivo': a.ultimoDispositivo,
        'ultima_app_version': a.ultimaAppVersion,
        'created_at': a.createdAt?.toIso8601String(),
        'creado_por': a.creadoPor,
        'pin_cambiado_en': a.pinCambiadoEn?.toIso8601String(),
        'debe_cambiar_pin': a.debeCambiarPin,
        'forzar_cambio_pin': a.forzarCambioPin,
        'intentos_fallidos': a.intentosFallidos,
        'ultimo_intento_fallido_en':
            a.ultimoIntentoFallidoEn?.toIso8601String(),
        'motivo_bloqueo': a.motivoBloqueo,
        'bloqueado_hasta': a.bloqueadoHasta?.toIso8601String(),
        'revocado_en': a.revocadoEn?.toIso8601String(),
        'tiene_sesion': a.tieneSesion,
        'sesion_expira_en': null,
        // Cura offline de acceso: la marca de «pendiente de
        // aplicar» viaja del caché a la ficha.
        'pendiente_sync': a.pendienteSync,
      };

  @override
  void initState() {
    super.initState();
    _cargar();
  }

  String _fmtFecha(dynamic v) {
    if (v == null) return '—';
    // D-01 (1.21): la RPC devuelve marcas con zona; se muestran
    // en hora de La Habana, no en la del dispositivo.
    final p0 = DateTime.tryParse('$v');
    final dt = p0 == null ? null : (p0.isUtc ? aHabana(p0) : p0);
    if (dt == null) return '—';
    String d2(int n) => n.toString().padLeft(2, '0');
    return '${d2(dt.day)}/${d2(dt.month)}/${dt.year} ${d2(dt.hour)}:${d2(dt.minute)}';
  }

  Future<void> _cargar() async {
    // Argón Acceso #4: la ficha de acceso es SOLO del dueño
    // (como ControlAcceso y Auditoría, que sí traían la
    // guarda): sin ella, un no-dueño que llegara a esta ruta
    // ejecutaba la RPC y veía teléfono, dispositivo e
    // historial del cliente.
    if (!AuthService().isOwner) {
      if (mounted) setState(() => _cargando = false);
      return;
    }
    // 1.28 (M4-A14): primera pintura desde el caché de
    // accesos (en memoria o el persistido de A14): la ficha
    // enseña los datos básicos al instante y la RPC los
    // sustituye al volver; si la red falla, la ficha se
    // queda con esos datos sellados, no con un error pelado.
    // 1.50 (A6b-21): esta carga es la vigente desde ya.
    final gen = ++_cargaGen;
    final cacheado = AccesoAppCache.instance.obtener(widget.clienteId);
    if (!mounted) return;
    setState(() {
      _cargando = true;
      if (cacheado != null && _acceso == null) {
        _acceso = _mapaDesdeCache(cacheado);
        _desdeCache = true;
      }
    });
    try {
      // Autoauditoría 1.22 #2: lectura con timeout (12 s): sin
      // tope, una conexión colgada dejaba «Cargando acceso…»
      // eterno (un cuelgue no es un error; el catch no corría).
      final res = await Supabase.instance.client
          .rpc(
            'detalle_acceso_cliente',
            params: {'p_cliente_id': widget.clienteId},
          )
          .timeout(const Duration(seconds: 12));
      final data = Map<String, dynamic>.from(res as Map);
      // 1.50 (A6b-21): una respuesta de una carga ya superada
      // se descarta entera.
      if (mounted && gen == _cargaGen) {
        setState(() {
          _acceso = Map<String, dynamic>.from(data['acceso'] as Map);
          _historial = _listaMapasSanitizada(data['historial'], 'historial');
          _auditoria = _listaMapasSanitizada(data['auditoria'], 'auditoria');
          _desdeCache = false;
          _cargando = false;
        });
      }
    } catch (e) {
      if (mounted && gen == _cargaGen) {
        // Cura offline de acceso: sin red, la ficha se
        // refresca desde el caché — que ya trae encima las
        // ops de acceso aún en cola (reflejo local): la
        // decisión del dueño se ve hecha también aquí.
        final cacheadoAhora =
            AccesoAppCache.instance.obtener(widget.clienteId);
        setState(() {
          _cargando = false;
          if (cacheadoAhora != null) {
            _acceso = _mapaDesdeCache(cacheadoAhora);
            _desdeCache = true;
          }
        });
        // 1.50 (A6b-22): el fallo se registra SIEMPRE y el
        // aviso nombra la causa real — antes la rama de caché
        // atribuía todo a «sin conexión» sin log, y un refresco
        // fallido sobre datos ya cargados callaba del todo.
        AppLog.error('ficha_acceso', 'cargar_fallo', d: '$e');
        if (_acceso == null) {
          mostrarSnack(context, 'Error al cargar la ficha: ${mensajeErrorAmable(e)}', significado: SignificadoChip.error);
        } else if (_desdeCache) {
          mostrarSnack(context,
              'No se pudo actualizar (${mensajeErrorAmable(e)}): se muestran los datos guardados del acceso.',
              significado: SignificadoChip.alerta);
        } else {
          mostrarSnack(context,
              'No se pudo actualizar el acceso (${mensajeErrorAmable(e)}): se muestran los datos de la última carga.',
              significado: SignificadoChip.alerta);
        }
      }
    }
  }

  Future<void> _refrescarTodo() async {
    await AccesoAppCache.instance.cargar();
    // 1.50 (A6b-21): tras el await de caché, sin mounted no
    // se entra en _cargar (su setState inicial ya va guardado,
    // pero la pantalla muerta no debe ni intentarlo).
    if (!mounted) return;
    await _cargar();
  }

  /// v1.4.1 (Pieza 2): las acciones viven en el helper compartido
  /// acciones_acceso.dart (las usa también el menú ⋮ de la lista).
  /// Este envoltorio conserva el indicador de ocupado de la ficha.
  Future<void> _conOcupado(Future<void> Function() accion) async {
    if (!mounted) return;
    setState(() => _ocupado = true);
    try {
      await accion();
    } finally {
      if (mounted) setState(() => _ocupado = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!AuthService().isOwner) {
      return Scaffold(
        appBar: appBarIron( 'Acceso del cliente'),
        body: const Center(
            child: Text('La ficha de acceso es solo el dueño.')),
      );
    }
    final nombre = '${_acceso?['nombre'] ?? 'Acceso del cliente'}';
    return Scaffold(
      // 1.25 T119 (F3-25): barra de la casa, no la de Material
      // pelada (era la única pantalla de la zona sin appBarIron).
      appBar: appBarIron(
        nombre,
        acciones: [
          IconButton(
            // 1.48 (F2A-06): el refresco de la AppBar se
            // anuncia con tooltip (020-20).
            tooltip: 'Actualizar datos del acceso',
            icon: const Icon(Icons.refresh_rounded),
            onPressed: _cargando ? null : _cargar,
          ),
        ],
      ),
      // 1.36 H-B1 (136-323): los estados del cuerpo
      // (cargando / error / datos / datos del caché)
      // CRUZAN con la transición de la casa, no se
      // sustituyen de golpe.
      body: CruceEstados(
        estado: _cargando && _acceso == null
            ? 'cargando'
            : _acceso == null
                ? 'error'
                : _desdeCache
                    ? 'cache'
                    : 'contenido',
        child: _cargando && _acceso == null
            ? const EstadoCargando(texto: 'Cargando acceso…')
            : _acceso == null
                // 1.36 H-B1 (136-521): el fallo de carga es
                // el EstadoError de la casa, CON Reintentar
                // (antes un texto pelado sin salida).
                ? EstadoError(
                    titulo: 'No se pudo cargar la ficha de acceso',
                    onReintentar: _cargar,
                  )
                : ListView(
                  padding: const EdgeInsets.all(AppEspacio.lg),
                  children: [
                    // 1.28 (M4-A14): sello cuando lo pintado
                    // es la foto guardada del caché.
                    if (_desdeCache) ...[
                      Row(
                        children: [
                          Icon(Icons.wifi_off_rounded,
                              size: 16, color: AppColores.alerta),
                          const SizedBox(width: AppEspacio.sm),
                          const Expanded(
                            child: Text(
                              'Datos guardados del acceso · el '
                              'historial necesita conexión.',
                              style: AppTexto.secundario,
                            ),
                          ),
                          if (_cargando)
                            const SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(
                                  strokeWidth: 2),
                            ),
                        ],
                      ),
                      const SizedBox(height: AppEspacio.md),
                    ],
                    _seccionDatos(),
                    const SizedBox(height: AppEspacio.lg),
                    // 20×20 T4 · S03-121: las ACCIONES van
                    // segundas, tras los datos y ANTES de la
                    // foto personal — quedaban terceras y
                    // fuera del primer pantallazo a 360 dp:
                    // la acción de restaurar el acceso es lo
                    // primero que se busca en esta ficha.
                    _seccionAcciones(),
                    // Ítem 12: foto personal del cliente — SOLO el
                    // dueño: con otro rol el widget ni se construye.
                    if (AuthService().isOwner) ...[
                      const SizedBox(height: AppEspacio.lg),
                      SeccionFotoPersonal(clienteId: widget.clienteId),
                    ],
                    const SizedBox(height: AppEspacio.lg),
                    _seccionHistorial(),
                    const SizedBox(height: AppEspacio.lg),
                    _seccionAuditoria(),
                  ],
                ),
      ),
    );
  }

  /// SL-2 G03-14: icono de cada fila de datos de la ficha
  /// de acceso (la fila en sí es FilaInfoFicha de la casa).
  static const _iconosDatoAcceso = {
    'Teléfono': Icons.phone_rounded,
    'Último acceso': Icons.login_rounded,
    'Total de accesos': Icons.format_list_numbered_rounded,
    'Dispositivo': Icons.phone_android_rounded,
    'Versión de la app': Icons.info_rounded,
    'Acceso creado': Icons.person_add_rounded,
    'PIN cambiado': Icons.pin_rounded,
    'PIN temporal sin cambiar': Icons.pin_rounded,
    'Cambio de PIN forzado': Icons.key_rounded,
    'Intentos fallidos': Icons.warning_amber_rounded,
    'Motivo de bloqueo': Icons.block_rounded,
    'Bloqueado hasta': Icons.lock_rounded,
    'Revocado el': Icons.block_rounded,
    'Sesión abierta': Icons.login_rounded,
  };

  Widget _dato(String etiqueta, String valor, {bool ultima = false}) {
    // SL-2 G03-14: antes esta sección construía su fila
    // propia (etiqueta de 150 px + valor); ahora usa la
    // fila de la casa, FilaInfoFicha, con la MISMA
    // información (misma etiqueta y mismo valor).
    return FilaInfoFicha(
      icono: _iconosDatoAcceso[etiqueta] ?? Icons.info_rounded,
      etiqueta: etiqueta,
      valor: valor,
      // 1.36 H-B1 (136-507): la última fila sin hairline.
      esUltima: ultima,
    );
  }

  // 1.40 (ADJ-SISG-11): las 4 secciones de esta ficha
  // van en la Tarjeta de la casa, no en Card cruda (el
  // cardTheme ya las vestía casi igual; es mantenimiento
  // de sistema, sin cambio de contenido).
  Widget _seccionDatos() {
    final a = _acceso!;
    // 1.28 (M4-A14/R1M4-M13): el bloqueo manual vigente
    // cuenta como bloqueado (la lista ya lo decía y esta
    // ficha pintaba «Activo»), y «Revocado» es SOLO el
    // revocado de verdad — un acceso inactivo sin revocar
    // se lee «Inactivo», como en el caché (A6).
    final bloqueado =
        a['esta_bloqueado'] == true || a['bloqueo_manual_vigente'] == true;
    final estado = a['revocado'] == true
        ? 'Revocado'
        : bloqueado
            ? 'Bloqueado'
            : a['activo'] != true
                ? 'Inactivo'
                : 'Activo';
    // 1.50 (B2b-15): el botón de salida vive FUERA de la
    // tarjeta de datos (u omitido el hueco si desdeFicha lo
    // hace redundante en otra pieza); la tarjeta es solo datos.
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Tarjeta(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Text('Datos del acceso',
                  style: AppTexto.subtitulo),
              const Spacer(),
              // 1.36 H-B1 (136-519): chip del sistema por
              // significado — Revocado (error) se
              // distingue de Inactivo (neutral); antes
              // ambos caían en el mismo gris crudo.
              ChipEstado.semantico(
                texto: estado,
                significado: estado == 'Activo'
                    ? SignificadoChip.exito
                    : estado == 'Bloqueado'
                        ? SignificadoChip.alerta
                        : estado == 'Revocado'
                            ? SignificadoChip.error
                            : SignificadoChip.neutral,
              ),
            ],
          ),
          // 1.48 (F2A-06): las ausencias NO se pintan con
          // guiones ni ceros inventados — la fila sin dato
          // se omite, como ya hacían Motivo de bloqueo y
          // Revocado el (020-12).
          if ('${a['telefono'] ?? ''}'.trim().isNotEmpty)
            _dato('Teléfono', '${a['telefono']}'),
          if (a['ultimo_acceso_en'] != null)
            _dato('Último acceso',
                '${tiempoRelativo(a['ultimo_acceso_en']?.toString())} (${_fmtFecha(a['ultimo_acceso_en'])})'),
          if (((a['total_accesos'] as num?) ?? 0) > 0)
            _dato('Total de accesos', '${a['total_accesos']}'),
          if ('${a['ultimo_dispositivo'] ?? ''}'.trim().isNotEmpty)
            _dato('Dispositivo', '${a['ultimo_dispositivo']}'),
          if ('${a['ultima_app_version'] ?? ''}'.trim().isNotEmpty)
            _dato('Versión de la app', '${a['ultima_app_version']}'),
          _dato('Acceso creado',
              a['creado_por'] == null
                  ? _fmtFecha(a['created_at'])
                  : '${_fmtFecha(a['created_at'])} · por ${a['creado_por']}'),
          if (a['pin_cambiado_en'] != null)
            _dato('PIN cambiado', _fmtFecha(a['pin_cambiado_en'])),
          // 1.50 (B2b-15): cero filas en cero — los estados
          // de PIN solo se pintan cuando son AFIRMATIVOS;
          // un «No» permanente no informa de nada.
          if (a['debe_cambiar_pin'] == true)
            _dato('PIN temporal sin cambiar', 'Sí'),
          if (a['forzar_cambio_pin'] == true)
            _dato('Cambio de PIN forzado', 'Sí'),
          if (((a['intentos_fallidos'] as num?) ?? 0) > 0)
            _dato('Intentos fallidos',
                '${a['intentos_fallidos']} · último: ${_fmtFecha(a['ultimo_intento_fallido_en'])}'),
          if (a['motivo_bloqueo'] != null)
            _dato('Motivo de bloqueo', '${a['motivo_bloqueo']}'),
          if (a['bloqueado_hasta'] != null)
            _dato('Bloqueado hasta', _fmtFecha(a['bloqueado_hasta'])),
          if (a['revocado_en'] != null)
            _dato('Revocado el', _fmtFecha(a['revocado_en'])),
          // Cura offline de acceso: si la foto trae una
          // decisión del dueño aún en cola, la ficha lo dice
          // — el estado que se ve es el decidido, y su
          // aplicación en el servidor está pendiente.
          if (a['pendiente_sync'] == true)
            _dato('Cambios pendientes de aplicar',
                'Se aplicarán al volver la conexión'),
          // 1.36 H-B1 (136-518): desde el caché el
          // vencimiento de la sesión NO viene (null):
          // se dice «vencimiento desconocido», no
          // «vence —».
          // 1.50 (B2b-15): la sesión cerrada («No») tampoco
          // ocupa fila permanente: solo la abierta se pinta.
          if (a['tiene_sesion'] == true)
            _dato(
                'Sesión abierta',
                a['sesion_expira_en'] == null
                    ? 'Sí (vencimiento desconocido)'
                    : 'Sí · vence '
                        '${_fmtFecha(a['sesion_expira_en'])}',
                ultima: true),
          // F3-25: fuera «Versión de sesión» (el token_version
          // crudo): jerga sin uso en la ficha — los cierres y
          // reseteos ya se ven en el historial de abajo.
        ],
      ),
        ),
        const SizedBox(height: AppEspacio.sm),
        OutlinedButton.icon(
            icon: const Icon(Icons.person_rounded, size: 18),
            // 1.39 (Argón M2-13): el rótulo dice lo que
            // el botón HACE según el origen (ver
            // [desdeFicha]): desde la ficha, pop de
            // vuelta a ella (136-230: abrir otra
            // FichaScreen duplicaba la pila); desde
            // Control de Acceso, navegación a la ficha.
            label: Text(widget.desdeFicha
                ? 'Volver a la ficha del cliente'
                : 'Ir a la ficha del cliente'),
            onPressed: () {
              if (widget.desdeFicha) {
                Navigator.of(context).pop();
              } else {
                Navigator.of(context).push(
                  RutaIron(
                    builder: (_) =>
                        FichaScreen(clienteId: widget.clienteId),
                  ),
                );
              }
            },
          ),
      ],
    );
  }

  Widget _seccionAcciones() {
    final a = _acceso!;
    // La compuerta de acciones conserva el criterio histórico
    // (revocado O inactivo = sin acciones plenas); el
    // bloqueado suma el bloqueo manual vigente (M13).
    final revocado = a['revocado'] == true || a['activo'] != true;
    final bloqueado =
        a['esta_bloqueado'] == true || a['bloqueo_manual_vigente'] == true;
    // F3-25: UN solo botón «Restablecer acceso» —
    // «Resetear PIN» y «Reenviar credenciales» eran
    // la misma RPC con distinto título de
    // confirmación; la confirmación unificada vive
    // en resetearPinAcceso (esReenvio: null).
    void accionRestablecer() {
      _conOcupado(() => resetearPinAcceso(
            context,
            clienteId: widget.clienteId,
            nombre: '${a['nombre'] ?? 'el cliente'}',
            telefono: '${a['telefono'] ?? ''}',
            esReenvio: null,
            alTerminar: _refrescarTodo,
          ));
    }
    // 20×20 T4 · S03-134/S03-136: UNA sola acción primaria
    // por estado, y es la que restaura en ese estado:
    // · revocado → «Reactivar acceso» (antes el principal
    //   era «Restablecer acceso» DESHABILITADO y reactivar
    //   quedaba plegado entre las ocasionales: la ficha
    //   enseñaba como salida un botón muerto y escondía
    //   el vivo).
    // · bloqueado → «Desbloquear» (vive en botonBloqueo
    //   como FilledButton) y «Restablecer acceso» baja a
    //   OutlinedButton: dos primarios a la vez se leían
    //   como dos salidas equivalentes y no lo son.
    // · resto → «Restablecer acceso», como hasta ahora.
    final principal = revocado
        ? FilledButton.icon(
            icon: const Icon(Icons.restore_rounded, size: 18),
            label: const Text('Reactivar acceso'),
            onPressed: _ocupado
                ? null
                : () => _conOcupado(() => accionSimpleAcceso(
                      context,
                      clienteId: widget.clienteId,
                      tipo: 'acceso_reactivar',
                      mensajeOk: 'Acceso reactivado.',
                      confirmarAntes: true,
                      titulo: 'Reactivar acceso',
                      texto:
                          'El cliente volverá a poder entrar a la app con su cuenta.',
                      alTerminar: _refrescarTodo,
                    )),
          )
        : bloqueado
            ? OutlinedButton.icon(
                icon: const Icon(Icons.pin_rounded, size: 18),
                label: const Text('Restablecer acceso'),
                onPressed: _ocupado ? null : accionRestablecer,
              )
            : FilledButton.icon(
                icon: const Icon(Icons.pin_rounded, size: 18),
                label: const Text('Restablecer acceso'),
                onPressed: _ocupado ? null : accionRestablecer,
              );
    // El bloqueo/desbloqueo responde al estado VIGENTE:
    // es la acción contextual, queda junto a la principal.
    final Widget? botonBloqueo = !revocado && !bloqueado
        ? OutlinedButton.icon(
            icon: const Icon(Icons.lock_rounded, size: 18),
            label: const Text('Bloquear'),
            onPressed: _ocupado
                ? null
                : () => _conOcupado(() => bloquearAcceso(context,
                    clienteId: widget.clienteId,
                    alTerminar: _refrescarTodo)),
          )
        : !revocado && bloqueado
            ? FilledButton.icon(
                icon: const Icon(Icons.lock_open_rounded, size: 18),
                label: const Text('Desbloquear'),
                onPressed: _ocupado
                    ? null
                    : () => _conOcupado(() => accionSimpleAcceso(
                          context,
                          clienteId: widget.clienteId,
                          tipo: 'acceso_desbloquear',
                          mensajeOk: 'Acceso desbloqueado.',
                          // 1.25 T88: la misma
                          // confirmacion que en la
                          // lista y en el menu.
                          confirmarAntes: true,
                          titulo: 'Desbloquear acceso',
                          texto:
                              '¿Desbloquear el acceso de este cliente?',
                          alTerminar: _refrescarTodo,
                        )),
              )
            : null;
    // SL-2 G03-2: las acciones OCASIONALES (forzar PIN,
    // cerrar sesión, revocar) ya no ocupan espacio
    // permanente de golpe: van PLEGADAS tras un solo
    // control que las resume. (20×20 T4 · S03-134:
    // reactivar salió del pliegue — es la acción
    // principal cuando el acceso está revocado.)
    final ocasionales = <Widget>[
      if (!revocado)
        OutlinedButton.icon(
          icon: const Icon(Icons.key_rounded, size: 18),
          label: const Text('Forzar cambio de PIN'),
          onPressed: _ocupado
              ? null
              : () => _conOcupado(() => accionSimpleAcceso(
                    context,
                    clienteId: widget.clienteId,
                    tipo: 'acceso_forzar_cambio_pin',
                    mensajeOk:
                        'En su próximo ingreso deberá cambiar el PIN.',
                    confirmarAntes: true,
                    titulo: 'Forzar cambio de PIN',
                    texto:
                        'En el próximo ingreso se le pedirá cambiar el PIN antes de entrar.',
                    alTerminar: _refrescarTodo,
                  )),
        ),
      if (!revocado)
        OutlinedButton.icon(
          icon: const Icon(Icons.logout_rounded, size: 18),
          label: const Text('Cerrar sesión remota'),
          onPressed: _ocupado
              ? null
              : () => _conOcupado(() => accionSimpleAcceso(
                    context,
                    clienteId: widget.clienteId,
                    tipo: 'acceso_cerrar_sesion',
                    mensajeOk:
                        'Sesión cerrada. Deberá entrar de nuevo.',
                    confirmarAntes: true,
                    titulo: 'Cerrar sesión remota',
                    texto:
                        'Su sesión actual dejará de funcionar al instante.',
                    alTerminar: _refrescarTodo,
                  )),
        ),
    ];
    // 1.50 (B2b-16): «Cambiar teléfono» se PROMOCIONA al
    // Wrap principal (es dato de identidad, no ocasional):
    // fuera del pliegue «Más acciones».
    // 20×20 T4 · S03-135: también con el acceso REVOCADO —
    // antes desaparecía justo entonces y obligaba a
    // reactivar con el número anterior (quizá ya perdido)
    // para poder cambiar el teléfono después.
    final Widget? botonTelefono = OutlinedButton.icon(
      icon: const Icon(Icons.phone_rounded, size: 18),
      label: const Text('Cambiar teléfono'),
      onPressed: _ocupado
          ? null
          : () => _conOcupado(() => cambiarTelefonoAcceso(
              context,
              clienteId: widget.clienteId,
              telefonoActual: '${a['telefono'] ?? ''}',
              alTerminar: _refrescarTodo)),
    );
    return Tarjeta(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('Acciones', style: AppTexto.subtitulo),
          // 1.50 (B2b-16): el progreso de _ocupado va BAJO el
          // título de la sección que trabaja, no al pie de
          // toda la tarjeta tras la zona delicada.
          if (_ocupado)
            const Padding(
              padding: EdgeInsets.only(top: AppEspacio.sm),
              child: LinearProgressIndicator(),
            ),
          const SizedBox(height: AppEspacio.sm),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              principal,
              if (botonBloqueo != null) botonBloqueo,
              if (botonTelefono != null) botonTelefono,
            ],
          ),
          if (ocasionales.isNotEmpty)
            ExpansionTile(
              tilePadding: EdgeInsets.zero,
              title: Text(
                  'Más acciones (${ocasionales.length})',
                  style: AppTexto.cuerpo),
              children: [
                Align(
                  alignment: Alignment.centerLeft,
                  child: Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: ocasionales,
                  ),
                ),
              ],
            ),
          // 1.36 H-B1 (136-522): lo DESTRUCTIVO vive en
          // su propio bloque final, fuera de «Más
          // acciones» — revocar no es una acción más
          // entre las ocasionales.
          if (!revocado) ...[
            const SizedBox(height: AppEspacio.md),
            const Divider(height: 1),
            const SizedBox(height: AppEspacio.sm),
            Text('Zona delicada',
                style: AppTexto.cuerpo.copyWith(
                    color: AppColores.errorTexto(context),
                    fontWeight: FontWeight.w600)),
            const SizedBox(height: AppEspacio.sm),
            Align(
              alignment: Alignment.centerLeft,
              child: OutlinedButton.icon(
                icon: const Icon(Icons.block_rounded, size: 18),
                label: const Text('Revocar acceso'),
                style: OutlinedButton.styleFrom(
                    foregroundColor:
                        AppColores.errorTexto(context)),
                onPressed: _ocupado
                    ? null
                    : () => _conOcupado(() => accionSimpleAcceso(
                          context,
                          clienteId: widget.clienteId,
                          tipo: 'acceso_revocar',
                          mensajeOk: 'Acceso revocado.',
                          confirmarAntes: true,
                          titulo: 'Revocar acceso',
                          texto:
                              'El cliente ya no podrá entrar a la app. Puedes reactivarlo cuando quieras.',
                          peligro: true,
                          alTerminar: _refrescarTodo,
                        )),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _seccionHistorial() {
    return Tarjeta(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('Historial de ingresos (últimos 20)',
              style: AppTexto.subtitulo),
          const SizedBox(height: AppEspacio.sm),
          // 1.39 (Argón M2-13): bajo caché, la lista
          // vacía NO es «sin ingresos»: es «no cargado»
          // — el historial solo viaja en la RPC.
          if (_historial.isEmpty && _desdeCache)
            const EstadoVacio(
              icono: Icons.cloud_off_rounded,
              titulo: 'Historial sin cargar',
              subtitulo:
                  'Necesita conexión: abre esta pantalla '
                  'con conexión para ver los ingresos.',
              sinMarco: true,
            )
          else if (_historial.isEmpty)
            const EstadoVacio(
              icono: Icons.login_rounded,
              titulo: 'Sin ingresos registrados todavía',
              subtitulo:
                  'Cuando el cliente entre a su app, salen aquí.',
              sinMarco: true,
            ),
          for (final h in _historial)
            ListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.login_rounded, size: 18),
              title: Text(_fmtFecha(h['ingresado_en'])),
              subtitle: Text(
                [
                  if (h['dispositivo'] != null) '${h['dispositivo']}',
                  if (h['app_version'] != null) 'v${h['app_version']}',
                ].join(' · '),
                style: AppTexto.secundario,
              ),
            ),
        ],
      ),
    );
  }

  Widget _seccionAuditoria() {
    return Tarjeta(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('Auditoría de este acceso',
              style: AppTexto.subtitulo),
          const SizedBox(height: AppEspacio.sm),
          // 1.39 (Argón M2-13): idem historial — bajo
          // caché, vacío = no cargado, no «sin acciones».
          if (_auditoria.isEmpty && _desdeCache)
            const EstadoVacio(
              icono: Icons.cloud_off_rounded,
              titulo: 'Auditoría sin cargar',
              subtitulo:
                  'Necesita conexión: abre esta pantalla '
                  'con conexión para ver las acciones.',
              sinMarco: true,
            )
          else if (_auditoria.isEmpty)
            const EstadoVacio(
              icono: Icons.history_rounded,
              titulo: 'Sin acciones registradas',
              subtitulo:
                  'Los bloqueos, reseteos y revocaciones salen aquí.',
              sinMarco: true,
            ),
          for (final u in _auditoria)
            ListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.history_rounded, size: 18),
              title: Text(
                  etiquetaAccionAcceso(u['accion'])),
              subtitle: Text(
                '${u['actor'] ?? 'sistema'} · ${_fmtFecha(u['creado_en'])}',
                style: AppTexto.secundario,
              ),
            ),
        ],
      ),
    );
  }
}
