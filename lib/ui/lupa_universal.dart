/// 1.32 «Mostrador Táctico» — Lupa de Comando Universal (G-07).
///
/// La lupa de la cabecera: busca SIN salir del marco sobre el
/// SQLite local — clientes por nombre en cualquier orden y sin
/// tildes, o por los últimos 4 dígitos del teléfono, y (solo
/// dueño) las herramientas del Panel por nombre y sinónimo.
/// Todo con las funciones PURAS del buscador del Panel de la
/// 1.25 ([buscarClientesPanel], [buscarFuncionesPanel],
/// [normalizarTextoPanel]): una sola tolerancia en la casa.
///
/// Recientes: los últimos 5 destinos usados (clientes o
/// funciones), en SharedPreferences. Nada de esto toca la red:
/// el espejo local es la fuente (Compuerta: pintar local).
library;

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../app_log.dart';
import '../auth.dart';
import '../cliente_banco.dart';
import '../cliente_protegido.dart';
import '../localdb.dart';
import 'admin.dart';
import 'app_bar.dart';
import 'auditoria.dart';
import 'auditoria_persona.dart';
import 'auditoria_silenciosa.dart';
import 'avisos_entrenador.dart';
import 'bandeja.dart';
import 'buscar.dart';
import 'categorias_suplemento.dart';
import 'centro_compras.dart';
import 'centro_control.dart';
import 'cola.dart';
import 'comparativa_mensual.dart';
import 'componentes.dart';
import 'congelaciones.dart';
import 'congelados.dart';
import 'control_acceso.dart';
import 'cumpleanos.dart';
import 'diseno.dart';
import 'editor_rutinas_gym.dart';
import 'ficha.dart';
import 'gastos.dart';
import 'historial_caja.dart';
import 'historial_ventas.dart';
import 'horario_gym.dart';
import 'hub_comunicacion.dart';
import 'incidencias/lista_incidencias.dart';
import 'incidencias_sync.dart';
import 'invitados.dart';
import 'marco.dart';
import 'pagos_por_metodo.dart';
import 'panel_buscador.dart';
import 'admin_secciones.dart';
import 'guia.dart';
import 'panel_bloque2.dart';
import 'panel_resto_config.dart';
import 'panel_resto_sistema.dart';
import 'plantillas_mensaje.dart';
import 'publicador.dart';
import 'tarifas_especiales.dart';
import 'panel_candado.dart';
import 'panel_comunidad.dart';
import 'panel_permisos.dart';
import 'panel_premios_hub.dart';
import 'panel_resto_caja.dart';
import 'papelera.dart';
import 'por_cobrar.dart';
import 'recordatorios.dart';
import 'reportes_plus.dart';
import 'reservas.dart';
import 'riesgo.dart';
import 'salud_sync_screen.dart';
import 'servicios_admin.dart';
import 'solicitudes_adelanto.dart';
import 'suplementos.dart';
import 'turnos_hub.dart';
import 'usuarios.dart';

/// Yunque Exhaustivo 1.35 (C-2): destinos del resolvedor que son
/// SOLO del dueño (pantallas que se autoprotegen o cuyo contenido
/// es del dueño: las dos de congelaciones y el Control de
/// Acceso). [abrirFuncionLupa] no navega a ellos con una sesión
/// que no sea la del dueño, aunque el id llegue por un reciente
/// guardado por otra sesión en el mismo aparato.
const destinosSoloDuenoLupa = <String>{
  'congelaciones',
  'congeladas',
  'usuarios',
  // YUNQUE 1.42 (F-02): la bandeja de reportes Plus decide
  // dinero del dueño; su destino queda declarado solo-dueño
  // como los demás, no solo protegido por los llamadores.
  'reportes_plus',
};

/// ¿El destino [id] de la Lupa es solo del dueño?
bool destinoLupaEsSoloDueno(String id) =>
    destinosSoloDuenoLupa.contains(id);

/// Yunque Exhaustivo 1.35 (C-2): los recientes de FUNCIONES de
/// la Lupa, con la MISMA puerta de rol que la búsqueda de
/// herramientas (en build, las funciones solo se buscan si
/// esDueno): para un no-dueño la lista es vacía, así un reciente
/// guardado por la sesión del dueño (la clave lupa_recientes_v1
/// no se limpia al cerrar sesión) no se ofrece a la sesión del
/// entrenador. PURO: [esDueno] entra como dato para fijarlo en
/// tests sin sesión.
List<FuncionPanel> recientesFuncionesLupa(List<String> recientes,
    {required bool esDueno}) {
  if (!esDueno) return const [];
  return recientesPanel(
      recientes.where((r) => !r.startsWith('cliente:')).toList());
}

/// Yunque Exhaustivo 1.37 (X3-03): recientes de CLIENTE que la
/// lupa puede PINTAR para el rol vigente, con el MISMO criterio
/// que los resultados de búsqueda (`buscarClientesPanel`
/// excluye al protegido por completo para un no-dueño): para
/// el no-dueño, el reciente de un protegido no se ofrece —
/// la clave `lupa_recientes_v1` es compartida entre sesiones
/// del mismo teléfono y un reciente del dueño sobrevivía al
/// cambio de sesión. Es filtro de PINTURA: el reciente NO se
/// borra del almacenamiento (sigue ahí para el dueño). Para
/// el dueño, sin cambio. PURO: [esDueno] entra como dato.
List<String> recientesClientesVisiblesLupa(List<String> recientes,
    List<Map<String, dynamic>> clientes,
    {required bool esDueno}) {
  final porId = {for (final c in clientes) '${c['id']}': c};
  return recientes.where((r) {
    if (!r.startsWith('cliente:')) return false;
    final c = porId[r.substring(8)];
    // 1.39 (G1-11, nº78 del consolidado): el ELIMINADO tampoco
    // se pinta — su fila del espejo sobrevive (sostiene pagos
    // anónimos) y el reciente lo resucitaba en la Lupa para
    // cualquier rol, dueño incluido.
    return c != null &&
        !LocalDb.esEliminadoDe(c) &&
        !esVistaProtegida(c, esDueno: esDueno);
  }).toList();
}

const _kRecientesLupa = 'lupa_recientes_v1';

/// 1.50 (B4a-14): tope de clientes que la lupa pinta; el
/// resto se ve en el Directorio («Ver todos»).
const kTopeClientesLupa = 12;
// 1.35 (UI-06): la fila de recientes enseña hasta 5
// destinos (antes 3), como el Directorio.
const _kMaxRecientesLupa = 5;

/// Resolvedor ÚNICO de destinos por id (1.32, Oleada 2 F1 —
/// desviación 3 de Argón): lo usan la Lupa y el buscador del
/// Panel clásico (admin.dart delega aquí todo lo que no está
/// atado al estado del Panel). Los destinos atados a estado
/// del Panel viejo (cierre de caja, liquidar, nómina,
/// exportaciones) saltan a su pestaña del Pilar 4 por
/// [MarcoNav]: el marco es su casa nueva.
///
/// [cerrarActual]: la Lupa es una pantalla pasajera y se
/// cierra antes de empujar el destino (true, el defecto); el
/// Panel queda DEBAJO del destino y no se cierra (false).
/// Los saltos de pilar siempre cierran la pantalla actual:
/// su destino es la cáscara, no una ruta encima.
///
/// Devuelve el futuro de la ruta empujada (completa al
/// volver), para que el llamador pueda recargar al regreso;
/// en los saltos de pilar completa de inmediato.
Future<void> abrirFuncionLupa(BuildContext context, String id,
    {bool cerrarActual = true}) {
  // Yunque Exhaustivo 1.35 (C-2): puerta de rol del resolvedor —
  // a un destino solo-dueño no se navega con otra sesión, venga
  // el id de donde venga (recientes incluidos). Sin sesión
  // resoluble se falla CERRADO, como esVistaProtegida.
  if (destinoLupaEsSoloDueno(id)) {
    var dueno = false;
    try {
      dueno = AuthService().isOwner;
    } catch (_) {
      dueno = false;
    }
    if (!dueno) return Future<void>.value();
  }
  // A10-26·o (SOL): el resolvedor puede recibir un contexto
  // ya muerto (el llamador navegó tras un await): sin
  // contexto válido no se navega — destino y orden de los
  // destinos válidos no cambian.
  if (!context.mounted) return Future<void>.value();
  var navegacion = Future<void>.value();
  void ir(Widget pantalla) {
    if (!context.mounted) return;
    if (cerrarActual) Navigator.of(context).pop();
    navegacion =
        Navigator.of(context).push(RutaIron(builder: (_) => pantalla));
  }

  void irPilar(VoidCallback salto) {
    if (!context.mounted) return;
    Navigator.of(context).pop();
    salto();
  }

  // A10-18·o: el resolvedor delega por familias.
  final resuelto = _destinoLupaNegocio(id, ir, irPilar) ||
      _destinoLupaClientes(id, ir, irPilar) ||
      _destinoLupaSistema(id, ir, irPilar,
          context: context, cerrarActual: cerrarActual);
  // A10-34·o (SOL): el CIERRE del resolvedor — un destino
  // que ninguna familia conoce ya no cae en silencio:
  // queda registrado con su id (un destino futuro sin
  // caso se caza en la bitácora, no en campo a ciegas).
  // Los destinos conocidos no cambian en nada.
  if (!resuelto) {
    AppLog.error('lupa', 'destino_desconocido', d: 'id=$id');
  }
  return navegacion;
}

/// A10-18·o: familia Negocio del resolvedor de la Lupa
/// (el switch gigante se partió por familias; ningún
/// destino ni el orden de casos cambian, e `ir`/`irPilar`
/// siguen siendo los únicos mecanismos de salto).
bool _destinoLupaNegocio(String id, void Function(Widget) ir,
    void Function(VoidCallback) irPilar) {
  switch (id) {
    case 'centro_control':
      ir(const CentroControlScreen());
    case 'comunicacion':
      ir(const HubComunicacionScreen());
    case 'arqueo':
      irPilar(() => MarcoNav.irANegocio('caja'));
    case 'cierre_caja':
      irPilar(() => MarcoNav.irANegocio('caja'));
    case 'liquidar':
      irPilar(() => MarcoNav.irANegocio('caja'));
    case 'extracto':
      ir(const CentroComprasScreen());
    case 'gastos':
      ir(const GastosScreen());
    case 'historial_caja':
      ir(const HistorialCajaScreen());
    case 'pagos_metodo':
      ir(const PagosPorMetodo());
    case 'comparativa':
      ir(const ComparativaMensual());
    case 'ingresos_periodo':
      ir(const IngresosPeriodoScreen());
    case 'nomina':
      irPilar(() => MarcoNav.irANegocio('nomina'));
    case 'nomina_precalculada':
      ir(const NominaPrecalculadaScreen());
    case 'adelantos':
      ir(const AdelantosListaScreen());
    case 'solicitudes_adelanto':
      ir(const SolicitudesAdelantoScreen());
    default:
      return false;
  }
  return true;
}

/// A10-18·o: familia Clientes del resolvedor de la Lupa
/// (el switch gigante se partió por familias; ningún
/// destino ni el orden de casos cambian, e `ir`/`irPilar`
/// siguen siendo los únicos mecanismos de salto).
bool _destinoLupaClientes(String id, void Function(Widget) ir,
    void Function(VoidCallback) irPilar) {
  switch (id) {
    case 'congelaciones':
      ir(const CongelacionesScreen());
    case 'usuarios':
      ir(const ControlAccesoScreen());
    case 'candado':
      ir(const PanelCandadoScreen());
    case 'recuperar':
      ir(const RiesgoScreen());
    case 'congeladas':
      ir(const CongeladosScreen());
    case 'papelera':
      ir(const PapeleraScreen());
    case 'cuentas_casa':
      ir(const CuentasCasaScreen());
    case 'vencimientos':
      irPilar(() => MarcoNav.irAClientes(
          const DestinoClientes(segmento: 'vencimientos', tabListas: 0)));
    case 'cumpleanos':
      ir(const CumpleanosScreen());
    case 'solicitudes_invitados':
      irPilar(() => MarcoNav.irAClientes(
          const DestinoClientes(segmento: 'invitados')));
    case 'invitados_frecuentes':
      ir(const InvitadosFrecuentesScreen());
    case 'plantillas':
      ir(const PlantillasScreen());
    case 'avisos_entrenadores':
      ir(const AvisosEntrenadorScreen());
    case 'avisos_clientes':
      // 1.32 (Fase 3): el destino es el Publicador
      // Unificado con el segmento de Avisos abierto.
      ir(const PublicadorScreen(segmentoInicial: 1));
    case 'recordatorios':
      ir(const RecordatoriosScreen());
    default:
      return false;
  }
  return true;
}

/// A10-18·o: familia Sistema del resolvedor de la Lupa
/// (el switch gigante se partió por familias; ningún
/// destino ni el orden de casos cambian, e `ir`/`irPilar`
/// siguen siendo los únicos mecanismos de salto).
bool _destinoLupaSistema(String id, void Function(Widget) ir,
    void Function(VoidCallback) irPilar,
    {required BuildContext context, required bool cerrarActual}) {
  switch (id) {
    case 'info_publica':
      ir(const InfoPublicaScreen());
    case 'entrenadores_apk':
      ir(const UsuariosScreen());
    case 'plan_turnos':
      ir(const TurnosHubScreen());
    case 'horario_apertura':
      ir(const HorarioGym());
    case 'permisos':
      ir(const PanelPermisos());
    case 'permisos_explicados':
      // 1.39 (G1-05, nº75 del consolidado): la puerta estaba
      // rota — se hacía pop() y DESPUÉS se usaba el context de
      // la pantalla ya salida para abrir el diálogo. Se captura
      // el Navigator ANTES del pop y el diálogo se abre con el
      // context del propio Navigator (que sobrevive al pop:
      // es el de la cáscara, no el de la Lupa). Con
      // cerrarActual=false (Panel) no hay pop y se usa el
      // context tal cual, como en admin.dart.
      if (cerrarActual) {
        final nav = Navigator.of(context);
        nav.pop();
        mostrarPermisosExplicados(nav.context);
      } else {
        mostrarPermisosExplicados(context);
      }
    case 'suplementos':
      ir(const SuplementosScreen());
    case 'categorias':
      ir(const CategoriasSuplementoScreen());
    case 'historial_ventas':
      ir(const HistorialVentasScreen());
    case 'fiados':
      ir(const PorCobrarScreen(pestanaInicial: 1));
    case 'sin_foto':
      ir(const SinFotoPrecioScreen());
    case 'botes':
      ir(const ServiciosAdminScreen());
    case 'reportes_plus':
      ir(const ReportesPlusScreen());
    case 'venta_plus':
      // ADJ-SISG-08: la puerta lleva a la pantalla donde
      // VIVEN los interruptores y el precio (Precios por
      // método); nada se mueve de sitio.
      ir(const PreciosMetodoScreen());
    case 'reservas':
      ir(const ReservasScreen());
    case 'biblioteca':
      ir(const BibliotecaScreen());
    case 'rutinas_gym':
      ir(const EditorRutinasGymScreen());
    case 'bandeja_gympedia':
      ir(const BandejaScreen());
    case 'precios_metodo':
      ir(const PreciosMetodoScreen());
    case 'tipos_pago':
      // FIX-TIPOS-G41: el destino es el Panel clásico con
      // la sección 'tipos' abierta — los handlers de tipos
      // viven en su estado; la pantalla genérica «Ajustes»
      // era el destino equivocado (confirmado en campo).
      ir(const AdminScreen(seccionInicial: 'tipos'));
    case 'tarifas':
      ir(const TarifasScreen());
    case 'bancarios':
      // FIX-TIPOS-G41: idem 'tipos_pago', sección
      // 'bancarios'.
      ir(const AdminScreen(seccionInicial: 'bancarios'));
    case 'pago_base':
      irPilar(() => MarcoNav.irANegocio('nomina'));
    case 'ajustes_gym':
      ir(const AjustesGymScreen());
    case 'registro_mensual':
      ir(const RegistroMensualScreen());
    case 'estado_sync':
      ir(const SaludSyncScreen());
    case 'cola_sync':
      ir(const ColaScreen());
    case 'historial_sync':
      ir(const HistorialSyncScreen());
    case 'verificacion_espejo':
      ir(const VerificacionEspejoScreen());
    case 'incidencias':
      ir(const ListaIncidenciasScreen());
    case 'incidencias_sync':
      ir(const IncidenciasSyncScreen());
    case 'premios':
      ir(const PremiosHubScreen());
    case 'comunidad':
      ir(const ComunidadPanelScreen());
    case 'errores_sync':
      ir(const ErroresSyncPanelScreen());
    case 'auditoria':
      ir(const AuditoriaScreen());
    case 'auditoria_persona':
      ir(const AuditoriaPersonaScreen());
    case 'anomalias':
      ir(const AuditoriaSilenciosaScreen());
    case 'mantenimiento':
      ir(const MantenimientoScreen());
    case 'copia':
      ir(const CopiaSeguridadScreen());
    case 'exportar_csv':
      irPilar(() => MarcoNav.irANegocio('reglas'));
    case 'exportar_excel':
      irPilar(() => MarcoNav.irANegocio('reglas'));
    case 'bitacora':
      irPilar(() => MarcoNav.irANegocio('reglas'));
    case 'bajada':
      ir(const BajadaCompletaScreen());
    default:
      return false;
  }
  return true;
}


/// La pantalla de la lupa: campo arriba, recientes con el
/// campo vacío y resultados (Clientes · Herramientas) al
/// teclear. Todo local.
class LupaUniversalScreen extends StatefulWidget {
  const LupaUniversalScreen({super.key});

  @override
  State<LupaUniversalScreen> createState() => _LupaUniversalScreenState();
}

class _LupaUniversalScreenState extends State<LupaUniversalScreen> {
  final _ctrl = TextEditingController();
  final _foco = FocusNode();
  final _auth = AuthService();
  List<Map<String, dynamic>> _clientes = const [];
  List<String> _recientes = const [];
  String _consulta = '';

  /// A10-03·o: los resultados de la búsqueda se calculan
  /// una vez por (consulta, lista de clientes, rol); antes
  /// cada build re-normalizaba todo el espejo por tecla.
  String? _cacheConsulta;
  List<Map<String, dynamic>>? _cacheBase;
  bool? _cacheEsDueno;
  List<Map<String, dynamic>> _cacheClientesRes = const [];
  List<FuncionPanel> _cacheFuncionesRes = const [];

  ({List<Map<String, dynamic>> clientes, List<FuncionPanel> funciones})
      _resultados(bool esDueno) {
    if (_cacheConsulta != _consulta ||
        !identical(_cacheBase, _clientes) ||
        _cacheEsDueno != esDueno) {
      _cacheConsulta = _consulta;
      _cacheBase = _clientes;
      _cacheEsDueno = esDueno;
      final buscando = _consulta.trim().isNotEmpty;
      // 1.50 (B4a-14): sin el tope de 8 del panel — la
      // lupa cuenta el total, pinta su tope propio (12) y
      // ofrece «Ver todos en el Directorio».
      _cacheClientesRes = buscando
          ? buscarClientesPanel(_consulta, _clientes, limite: 100000)
          : const [];
      _cacheFuncionesRes = (buscando && esDueno)
          ? buscarFuncionesPanel(_consulta)
          : const <FuncionPanel>[];
    }
    return (clientes: _cacheClientesRes, funciones: _cacheFuncionesRes);
  }
  // 1.36 H-B2 (136-572): la primera carga del espejo se
  // distingue del vacío: hasta que termina, hay indicador.
  bool _cargando = true;
  // 1.36 H-C1 (136-571): el fallo del espejo tiene estado
  // propio (con Reintentar); ya no se funde con el vacío.
  bool _errorCarga = false;

  @override
  void initState() {
    super.initState();
    _cargar();
    // 136-579: foco al entrar, como en el panel buscador.
    WidgetsBinding.instance
        .addPostFrameCallback((_) => _foco.requestFocus());
  }

  @override
  void dispose() {
    _ctrl.dispose();
    _foco.dispose();
    super.dispose();
  }

  Future<void> _cargar() async {
    try {
      final filas = await LocalDb.instance.allMirror('clientes');
      final prefs = await SharedPreferences.getInstance();
      if (!mounted) return;
      // 1.36 H-C1 (136-573): poda de recientes caducos al
      // cargar — cliente que ya no está en el espejo o
      // función que ya no existe en el catálogo.
      final idsClientes = {for (final c in filas) '${c['id']}'};
      final idsFunciones = {for (final f in catalogoFuncionesPanel) f.id};
      final guardados =
          prefs.getStringList(_kRecientesLupa) ?? const [];
      final vigentes = guardados
          .where((r) => r.startsWith('cliente:')
              ? idsClientes.contains(r.substring(8))
              : idsFunciones.contains(r))
          .toList();
      if (vigentes.length != guardados.length) {
        await prefs.setStringList(_kRecientesLupa, vigentes);
      }
      setState(() {
        // 1.39 (G-G-02): los resultados de clientes de la
        // lupa pasan el mismo filtro del padrón ofrecido
        // (con sesión del banco, solo clientes de prueba).
        // La poda de recientes de arriba sigue contra la
        // lista COMPLETA: un reciente real no se borra del
        // guardado, solo deja de pintarse en esta sesión
        // (recientesClientesVisiblesLupa resuelve contra
        // esta lista ya filtrada).
        _clientes = padronOfrecibleBanco(filas,
            sesionBanco: _auth.esSesionBanco);
        _recientes = vigentes;
        _cargando = false;
        _errorCarga = false;
      });
    } catch (_) {
      // 1.36 H-C1 (136-571): el fallo se DICE (estado de
      // error con Reintentar), no se disfraza de vacío.
      if (mounted) {
        setState(() {
          _cargando = false;
          _errorCarga = true;
        });
      }
    }
  }

  // 1.36 H-B2 (136-581): borrado individual y total de
  // recientes, persistido en la misma clave.
  Future<void> _borrarReciente(String id) async {
    setState(() =>
        _recientes = _recientes.where((r) => r != id).toList());
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList(_kRecientesLupa, _recientes);
    } catch (_) {}
  }

  Future<void> _borrarRecientes() async {
    // F2G-19 (125-08): los recientes son un caché rehacedero —
    // sin diálogo de confirmación, pero CON deshacer en el aviso.
    final anteriores = _recientes;
    setState(() => _recientes = const []);
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_kRecientesLupa);
    } catch (_) {}
    if (!mounted) return;
    mostrarSnack(
      context,
      'Recientes borrados',
      accion: 'Deshacer',
      alAccion: () async {
        // A10-25·o: el aviso puede sobrevivir a la
        // pantalla (Deshacer tocado tras salir de la
        // lupa): sin esta guarda, el setState caía sobre
        // un State desmontado.
        if (!mounted) return;
        setState(() => _recientes = anteriores);
        try {
          final prefs = await SharedPreferences.getInstance();
          await prefs.setStringList(_kRecientesLupa, anteriores);
        } catch (_) {}
      },
    );
  }

  Future<void> _registrarReciente(String id) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final lista = [
        id,
        ..._recientes.where((r) => r != id),
      ].take(_kMaxRecientesLupa).toList();
      await prefs.setStringList(_kRecientesLupa, lista);
    } catch (_) {}
  }

  void _abrirCliente(int clienteId) {
    // A10-26·o (SOL): no navegar con el State ya desmontado.
    if (!mounted) return;
    _registrarReciente('cliente:$clienteId');
    Navigator.of(context).pop();
    Navigator.of(context).push(
      RutaIron(builder: (_) => FichaScreen(clienteId: clienteId)),
    );
  }

  void _abrirFuncion(FuncionPanel f) {
    // Yunque Exhaustivo 1.35 (C-2): la misma puerta que la
    // búsqueda de herramientas — las funciones del Panel solo
    // se ofrecen (y solo se abren) con la sesión del dueño; un
    // toque sobre un reciente de otra sesión no navega.
    if (!_auth.isOwner) return;
    _registrarReciente(f.id);
    abrirFuncionLupa(context, f.id);
  }

  Widget _filaCliente(Map<String, dynamic> c, {bool compacta = false}) {
    final id = (c['id'] as num?)?.toInt() ?? 0;
    // 1.35 (UI-05): la fila del directorio (foto, chip de
    // estado) en vez del ListTile pelado: el estado del
    // cliente se decide en el propio resultado. La línea
    // de contacto solo desambigua cuando la vista no es
    // protegida (la regla de FilaCliente: un protegido
    // nunca filtra su contacto a un no-dueño). La acción
    // directa de WhatsApp NO se duplica aquí: su regla
    // entera (pausa, Casa, mensaje) vive en Buscar y la
    // fila abre la ficha, donde la acción existe.
    return FilaCliente(
      cliente: c,
      compacta: compacta,
      desambiguar: !esVistaProtegida(c, esDueno: _auth.isOwner),
      onTap: id > 0 ? () => _abrirCliente(id) : null,
    );
  }

  @override
  Widget build(BuildContext context) {
    final esDueno = _auth.isOwner;
    final buscando = _consulta.trim().isNotEmpty;
    final res = _resultados(esDueno);
    final clientesRes = res.clientes;
    final funcionesRes = res.funciones;
    return Scaffold(
      // 1.35 (UI-05): la cabecera de la casa, no un AppBar
      // crudo.
      appBar: appBarIron( 'Buscar en el gym'),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(
                AppEspacio.lg, AppEspacio.md, AppEspacio.lg, AppEspacio.sm),
            child: Row(
              children: [
                Expanded(
                  child: CampoTexto(
                    controller: _ctrl,
                    focusNode: _foco,
                    accionTexto: TextInputAction.search,
                    onSubmitted: (_) => _foco.unfocus(),
              // F2G-19 (125-01): el hint promete solo lo que
              // este rol puede encontrar (herramientas = dueño).
              hint: esDueno
                  ? 'Nombre, teléfono o herramienta…'
                  : 'Nombre o teléfono…',
                    icono: Icons.search_rounded,
                    onChanged: (v) => setState(() => _consulta = v),
                  ),
                ),
                // 1.50 (B4a-09): limpiar la lupa con el
                // hueco de 48 dp reservado siempre (la
                // lupa no tenía cómo limpiar sin borrar
                // a mano carácter a carácter).
                SizedBox(
                  width: 48,
                  child: _consulta.isNotEmpty
                      ? IconButton(
                          icon: const Icon(Icons.clear_rounded),
                          tooltip: 'Limpiar búsqueda',
                          onPressed: () {
                            _ctrl.clear();
                            setState(() => _consulta = '');
                          },
                        )
                      : null,
                ),
              ],
            ),
          ),
          Expanded(
            // 136-578: cruce por modo (recientes/resultados)
            // con clave, sin sustituir de golpe.
            child: AnimatedSwitcher(
              duration:
                  AppMovimiento.resuelta(context, AppMovimiento.corta),
              child: _cargando && _clientes.isEmpty && _recientes.isEmpty
                  ? const EstadoCargando(
                      key: ValueKey('lupa-cargando'),
                      texto: 'Cargando los datos del gym…')
                  : _errorCarga && _clientes.isEmpty && !buscando
                      ? EstadoError(
                          key: const ValueKey('lupa-error'),
                          titulo: 'No se pudieron leer los datos',
                          detalle: 'La búsqueda no tiene datos de '
                              'clientes que consultar en este '
                              'teléfono todavía.',
                          onReintentar: _cargar)
                      : !buscando
                      ? _recientesVista()
                      : _listaResultados(clientesRes, funcionesRes,
                          esDueno: esDueno),
            ),
          ),
        ],
      ),
    );
  }

  /// A10-04·o: la lista de resultados es perezosa
  /// (ListView.builder sobre descriptores); antes se
  /// construían todas las filas en cada build.
  Widget _listaResultados(
    List<Map<String, dynamic>> clientesRes,
    List<FuncionPanel> funcionesRes, {
    required bool esDueno,
  }) {
    // 1.50 (B4a-14): rótulos con conteo, tope de 12
    // clientes y «Ver todos» cuando hay más.
    final visibles = clientesRes.length > kTopeClientesLupa
        ? clientesRes.sublist(0, kTopeClientesLupa)
        : clientesRes;
    final items = <Object>[
      if (clientesRes.isNotEmpty) 'h:CLIENTES (${clientesRes.length})',
      ...visibles,
      if (clientesRes.length > kTopeClientesLupa) 'vertodos',
      if (funcionesRes.isNotEmpty)
        'h:HERRAMIENTAS (${funcionesRes.length})',
      ...funcionesRes,
      if (clientesRes.isEmpty && funcionesRes.isEmpty) 'vacio',
    ];
    return ListView.builder(
      key: const ValueKey('lupa-resultados'),
      itemCount: items.length,
      itemBuilder: (context, i) {
        final it = items[i];
        if (it is String) {
          if (it == 'vertodos') {
            return ListTile(
              key: const ValueKey('lupa-ver-todos'),
              leading: const Icon(Icons.people_rounded),
              title: const Text('Ver todos en el Directorio'),
              subtitle:
                  Text('${clientesRes.length} clientes coinciden'),
              trailing: const Icon(Icons.chevron_right_rounded),
              onTap: () => Navigator.of(context).push(RutaIron(
                  builder: (_) => BuscarScreen(
                      consultaInicial: _consulta.trim()))),
            );
          }
          if (it == 'vacio') {
            // F2G-19 (125-05): el vacío dice la causa
            // real, no culpa siempre a la sync.
            return EstadoVacio(
              icono: Icons.search_off_rounded,
              titulo: 'Sin resultados para esa búsqueda',
              subtitulo: _errorCarga
                  ? 'Los datos de clientes no se '
                      'pudieron leer en este teléfono; '
                      'las herramientas sí se pueden '
                      'buscar.'
                  : 'Ningún cliente'
                      '${esDueno ? ' ni herramienta' : ''} '
                      'coincide con lo que escribiste.',
              // 1.50 (B4a-14): con error de carga, el
              // vacío con búsqueda también OFRECE el
              // reintento (antes solo lo nombraba).
              textoAccion: _errorCarga ? 'Reintentar' : null,
              onAccion: _errorCarga ? _cargar : null,
            );
          }
          // 1.39 (GC-01): variante pagina — esta lista no
          // aporta margen horizontal y la variante sección
          // (horizontal 0) dejaba el rótulo pegado al borde.
          return EncabezadoSeccion(
              titulo: it.substring(2),
              variante: VarianteEncabezado.pagina);
        }
        if (it is Map<String, dynamic>) return _filaCliente(it);
        final f = it as FuncionPanel;
        return ListTile(
          leading: Icon(f.icono),
          title: Text(f.titulo),
          subtitle: f.detalle == null ? null : Text(f.detalle!),
          // 1.50 (B4a-14): la herramienta también dice
          // que se puede tocar (chevron, como el cliente).
          trailing: const Icon(Icons.chevron_right_rounded),
          onTap: () => _abrirFuncion(f),
        );
      },
    );
  }

  /// A10-15·o: el vacío de recientes, en un solo sitio
  /// (antes el mismo bloque se repetía tras el filtrado).
  Widget _vacioRecientes() {
    // 136-577: vacío centrado de la casa (antes un párrafo
    // suelto en la esquina).
    return EstadoVacio(
      key: const ValueKey('lupa-recientes'),
      icono: Icons.history_rounded,
      titulo: 'Sin recientes todavía',
      subtitulo: 'Escribe un nombre (en cualquier orden, sin '
          'tildes) o los últimos 4 dígitos de un teléfono'
          '${_auth.isOwner ? ' o el nombre de una herramienta.' : '.'}',
    );
  }

  Widget _recientesVista() {
    if (_recientes.isEmpty) {
      return _vacioRecientes();
    }
    // C-2: los recientes de funciones pasan por la puerta de
    // rol (recientesFuncionesLupa); los de cliente, por la
    // suya (recientesClientesVisiblesLupa, X3-03).
    final funciones =
        recientesFuncionesLupa(_recientes, esDueno: _auth.isOwner);
    final porId = {for (final c in _clientes) '${c['id']}': c};
    // X3-03: los recientes de cliente pasan TAMBIÉN por la
    // puerta de rol (recientesClientesVisiblesLupa): para el
    // no-dueño, un protegido no se pinta ni cuenta como
    // visible, igual que en los resultados de búsqueda.
    final recientesClientesVisibles = recientesClientesVisiblesLupa(
            _recientes, _clientes,
            esDueno: _auth.isOwner)
        .toSet();
    // 1.36 H-C1 (136-573): la cabecera RECENTES solo se
    // pinta si queda algo VISIBLE tras el filtrado (rol e
    // ids caducos); si todo se filtró, el vacío honesto.
    final hayClientesVisibles = recientesClientesVisibles.isNotEmpty;
    if (!hayClientesVisibles && funciones.isEmpty) {
      return _vacioRecientes();
    }
    return ListView(
      key: const ValueKey('lupa-recientes'),
      children: [
        // 136-581: «Borrar recientes» en el propio encabezado.
        // 1.39 (GC-01): variante pagina, como los rótulos de
        // resultados — la lista no aporta margen horizontal.
        EncabezadoSeccion(
          titulo: 'RECIENTES',
          variante: VarianteEncabezado.pagina,
          accionTexto: 'Borrar recientes',
          onAccion: _borrarRecientes,
        ),
        for (final r in _recientes) ...[
          if (recientesClientesVisibles.contains(r))
            // 136-581: borrado individual por fila.
            // A10-15·o: el cliente se resuelve una vez.
            Builder(builder: (context) {
              final cli = porId[r.substring(8)]!;
              return FilaCliente(
                cliente: cli,
                compacta: true,
                desambiguar:
                    !esVistaProtegida(cli, esDueno: _auth.isOwner),
                trailing: IconButton(
                  // F2G-13 (125-09): área de toque de 48 dp aunque
                  // el glifo siga en 18.
                  constraints:
                      const BoxConstraints(minWidth: 48, minHeight: 48),
                  icon: const Icon(Icons.close_rounded, size: 18),
                  tooltip: 'Quitar de recientes',
                  onPressed: () => _borrarReciente(r),
                ),
                onTap: () =>
                    _abrirCliente((cli['id'] as num).toInt()),
              );
            }),
          if (!r.startsWith('cliente:'))
            for (final f in funciones)
              if (f.id == r)
                ListTile(
                  leading: Icon(f.icono),
                  title: Text(f.titulo),
                  trailing: IconButton(
                    icon: const Icon(Icons.close_rounded, size: 18),
                    tooltip: 'Quitar de recientes',
                    onPressed: () => _borrarReciente(r),
                  ),
                  onTap: () => _abrirFuncion(f),
                ),
        ],
      ],
    );
  }
}
