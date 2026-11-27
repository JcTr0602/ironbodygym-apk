/// Pantalla principal: rediseño v1.3.3 (#9).
/// Cabecera compacta + dock de acciones + tarjeta financiera por rol +
/// chips de alerta + grid de módulos. Sin pérdida de pantallas.
library;

import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:uuid/uuid.dart';

import '../auth.dart';
import '../bloque3.dart';
import '../cliente_protegido.dart';
import '../localdb.dart';
import '../negocio.dart';
import '../plus_reportes.dart';
import '../nomina_calc.dart';
import '../nomina_precalc.dart';
import '../nomina_total.dart';
import '../novedades.dart';
import '../perfil.dart';
import '../permisos_entrenador.dart';
import '../cierre_automatico.dart';
import '../conciliacion.dart';
import 'diagnostico_espejo_card.dart';
import 'dialogo_pin.dart';
import 'skeleton.dart';
import 'cierre_sesion.dart';
import '../sync.dart';
import '../theme.dart';
import '../tiempo.dart';
import '../version_app.dart';
import '../version_aviso.dart';
import '../tipos_pago.dart';
import 'transferencia.dart';
import 'buzon_dueno.dart';
import 'horario_gym.dart';
import 'reservas.dart';
import 'servicios.dart';
import 'servicios_admin.dart';
import 'solicitudes_adelanto.dart';
import 'ajustes.dart';
import 'actividad.dart';
import 'arranque_marca.dart';
import 'ayuda.dart';
import 'buscar.dart';
import 'bandeja_whatsapp.dart';
import 'cola.dart';
import 'conciliacion.dart';
import 'componentes.dart';
import 'permisos_ui.dart';
import 'cumpleanos.dart';
import 'dashboard.dart';
import 'detalle_pendiente.dart';
import 'pendiente.dart';
import 'gastos.dart';
import 'diseno.dart';
import 'inscribir.dart';
import 'mi_nomina.dart';
import 'mi_dia.dart';
import 'mi_turno.dart';
import '../fotos_cola.dart';
import 'auditoria.dart';
import 'foto_elegir.dart';
import 'lupa_universal.dart';
import 'marco.dart';
import 'pilar_clientes.dart';
import 'pilar_negocio.dart';
import 'pilar_tienda.dart';
import 'primitivas.dart';
import 'por_decidir.dart';
import 'salud_sync_screen.dart';
import 'hub_turnos.dart';
import 'indice_secciones.dart';
import 'turno_abrir.dart';
import 'nomina.dart';
import 'pago.dart';
import 'pago_diario.dart';
import 'pagaron_mes.dart';
import 'suplementos.dart';
import 'pin_lock.dart';
import '../app_log.dart';
import '../turno_service.dart';
import '../turnos_resolucion.dart';
import '../errores_sync.dart';

/// v1.6.0 (pedido de Jc): clave DURABLE del descarte del aviso de
/// turno sin reporte: «sin_reporte:<fecha>:<turno>». La DETECCIÓN
/// (turnosSinReporte en negocio.dart) no cambia; solo el filtrado
/// de presentación: el descarte se guarda en SharedPreferences y
/// oculta únicamente ESA instancia (otro día u otro turno = aviso
/// nuevo). Función pura, testeable.
String claveDescarteSinReporte(String fechaIso, String turno) =>
    'sin_reporte:$fechaIso:$turno';

/// v1.8.0 (pedido de Jc): señal de «personas esperando» del dueño
/// en Home — reportes App Plus pendientes de confirmar. Es la
/// fila de «Necesita tu atención» del Panel donde hay una
/// PERSONA esperando respuesta; Jc no debe tener
/// que entrar a Administración para enterarse de que existen.
/// (1.40: las solicitudes de inscripción de invitados murieron
/// con la conversión automática — inscribir ya enlaza la
/// cuenta solo, sin gestión que atender.)
///
/// Agregación pura y testeable: el conteo llega de la MISMA
/// RPC que consume el Panel (segundo pase de _cargar en Home,
/// fail-silent sin conexión); aquí solo se decide si
/// la señal se pinta. Un conteo negativo (no debería existir) no
/// resta: se trata como 0.
class SenalAtencion {
  /// Reportes App Plus pendientes de confirmar.
  final int reportesPlus;

  /// SL-3 (G01-2): la consulta de reportes FALLÓ en el
  /// último pase: su conteo no es un cero verificado, es un
  /// «sin verificar». El cero solo se afirma con lectura
  /// buena (misma disciplina que Por Decidir y que el
  /// BandejaSwr del Panel).
  final bool reportesSinVerificar;

  const SenalAtencion({
    this.reportesPlus = 0,
    this.reportesSinVerificar = false,
  });

  /// ¿La consulta quedó sin verificar?
  bool get sinVerificar => reportesSinVerificar;

  /// Qué quedó sin verificar, en palabras («reportes App
  /// Plus»); '' si todo se pudo leer.
  String get textoSinVerificar {
    final partes = <String>[
      if (reportesSinVerificar) 'reportes App Plus',
    ];
    return partes.join(' · ');
  }

  static int _sano(int n) => n < 0 ? 0 : n;

  /// Total de personas esperando atención.
  int get total => _sano(reportesPlus);

  /// 1.25 T116 (F1-09): el desglose en palabras («1 reporte
  /// Plus») para que la fila de Home diga QUÉ espera dentro,
  /// no solo cuántos.
  String get desglose {
    final partes = <String>[];
    final p = _sano(reportesPlus);
    if (p > 0) {
      partes.add(p == 1 ? '1 reporte Plus' : '$p reportes Plus');
    }
    return partes.join(' · ');
  }

  /// La señal solo se pinta si hay alguien esperando.
  bool get visible => total > 0;
}

/// 1.23 (B2): urgencias que la pestaña «Hoy» anuncia estando en
/// Módulos — atrasados + incidencias abiertas + personas
/// esperando la atención del dueño. Función pura para test.
///
/// 1.36 (136-237): esta cifra NO es la de Vencimientos ni
/// pretende serlo — es el agregado de urgencias de TODA la
/// casa sobre el pilar Mostrador (atrasados todos, avisados
/// o no, sin los de hoy; más incidencias y atención). La
/// cifra de vencimientos «por avisar» es otra y tiene su
/// fórmula única en `conteoPastillaVencimientos`
/// (negocio.dart), declarada en su propio segmento.
int urgenciasHome({
  required int atras,
  required int incidencias,
  required int atencion,
}) =>
    atras + incidencias + atencion;

/// 1.25 Panel 19: la estación diaria personalizable — los
/// bloques del nivel «Hoy» que cada quien puede mostrar u
/// ocultar. (El bloque 'mostrador' de las acciones rápidas
/// se jubiló en la 1.32 — viven en el Dock del marco — y
/// su id guardado se descarta solo al leer, ver
/// bloquesVisiblesEstacion.)
const bloquesEstacionDiaria =
    <({String id, String titulo, String ayuda})>[
  (
    id: 'finanzas',
    titulo: 'Dinero del día e informe',
    ayuda: 'El titular del día y «Tu mes», según tu rol',
  ),
  (
    id: 'bandeja',
    titulo: 'Bandeja de WhatsApp',
    ayuda: 'La fila de avisos del día en Atención hoy (solo dueño)',
  ),
  (
    id: 'alertas',
    titulo: 'Tira de alertas',
    ayuda: 'Los avisos urgentes bajo Por Decidir',
  ),
];

/// 1.37 (137-01 · G06-28): ¿este cambio de ciclo de vida
/// SELLA la actividad del usuario? Solo `paused` — la
/// salida real a segundo plano. `inactive` NO: en Android
/// el retorno pasa por `inactive` ANTES de `resumed`, y
/// sellar ahí dejaba el transcurrido en ~0 al revisar, así
/// que el bloqueo por inactividad se anulaba a sí mismo
/// en el retorno con el proceso vivo (en frío sí
/// funcionaba: sin proceso no hay `inactive` de retorno).
/// Un `inactive` sin `paused` es transitorio (diálogos
/// del sistema, cortina de notificaciones): no es ni
/// salida ni vuelta. PURO, testeable.
bool selloActividadEn(AppLifecycleState estado) =>
    estado == AppLifecycleState.paused;

/// 1.38 (ARGON-137 A4): ¿se sella la actividad con este
/// cambio de ciclo de vida? NO si el bloqueo por PIN está
/// EN PANTALLA: con PinLockScreen montada, un `paused`
/// (salir a Home, matar desde recientes) sellaba «ahora»
/// y la reapertura en frío dentro de la ventana de
/// inactividad veía transcurrido ≈ 0 y abría la principal
/// SIN PIN — el bloqueo quedaba anulado justo cuando más
/// falta hacía. Con el PIN en pantalla no hay actividad
/// que sellar: la sesión sigue bloqueada. PURO, testeable.
///
/// 1.39 (Argón H-04): TAMPOCO durante la ventana del
/// arranque en frío ([arranquePendiente]): la revisión
/// de bloqueo aún no ha corrido — la pantalla de PIN
/// todavía no existe — y sellar «ahora» renovaba la
/// ventana de inactividad ANTES de que el candado
/// pudiera pedir el PIN: minimizar la app en esa
/// ventana eludía el bloqueo en la siguiente apertura.
/// Mientras el arranque está pendiente, la sesión se
/// trata como bloqueada a efectos del sello.
bool debeSellarActividad(AppLifecycleState estado,
        {required bool pinEnPantalla,
        bool arranquePendiente = false}) =>
    selloActividadEn(estado) && !pinEnPantalla && !arranquePendiente;

const kEstacionDiariaKey = 'home_estacion_bloques_v1';

/// PURO (Panel 19): los bloques visibles desde lo
/// guardado — sin guardado, todos; con guardado, solo
/// los ids conocidos (uno de otra versión no rompe nada).
Set<String> bloquesVisiblesEstacion(List<String>? guardados) {
  final conocidos = {for (final b in bloquesEstacionDiaria) b.id};
  if (guardados == null) return {...conocidos};
  return guardados.where(conocidos.contains).toSet();
}

/// 1.39 (G-G-02): la franja permanente de la cuenta del
/// banco de pruebas. Se monta SOLO con sesión del banco
/// (para cualquier otra sesión ni se construye: cero
/// espacios muertos), sobre el contenido de la principal
/// en cualquier variante de rol, y no se puede descartar:
/// quien corre el banco debe ver en todo momento que está
/// en una cuenta de prueba, limitada a sus clientes
/// «Prueba Banco …» (la barrera dura sigue en el
/// servidor; esto es la cara).
class FranjaCuentaPrueba extends StatelessWidget {
  const FranjaCuentaPrueba({super.key});

  @override
  Widget build(BuildContext context) {
    return Container(
      key: const ValueKey('franja-cuenta-prueba'),
      width: double.infinity,
      color: AppColores.alerta,
      padding: const EdgeInsets.symmetric(
          horizontal: AppEspacio.lg, vertical: AppEspacio.sm),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          const Icon(Icons.science_rounded,
              size: 16, color: Colors.black87),
          const SizedBox(width: AppEspacio.sm),
          Flexible(
            child: Text(
              'CUENTA DE PRUEBA · Prueba Banco — '
              'solo clientes de prueba',
              style: AppTexto.etiqueta.copyWith(
                  color: Colors.black87,
                  fontWeight: FontWeight.w700),
              textAlign: TextAlign.center,
            ),
          ),
        ],
      ),
    );
  }
}

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});
  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen>
    with WidgetsBindingObserver {
  // 1.25 Panel 19: bloques visibles de la estación diaria.
  Set<String> _bloquesHoy = bloquesVisiblesEstacion(null);
  int _vencen = 0;
  int _atras = 0;
  // H2 (estéticas 1.19): atrasados de más de 30 días, separados
  // del total para el color del badge de Vencimientos.
  int _atras30 = 0;
  double _pendiente = 0; // v1.3.3: pendiente a entregar (entrenador)
  int _pagaronMes = 0; // v1.4.0: clientes únicos que pagaron el mes
  // 1.25 T43: denominador del anillo de salud del mes.
  int _activosMes = 0;
  // (La serie de los últimos 7 días de la 1.25 T45 se
  // jubiló en la 1.38 con su gráfica — decisión de Jc.)
  // 1.32 (Yunque exhaustivo, fila Y-1): el conteo «al día»
  // del Pulso vivía en la celda de la tarjeta jubilada;
  // 1.35 (M-2) retira la fila «Vencidos / Al día» del
  // Mostrador (el atraso vive solo en Atención hoy) y el
  // campo se jubila con ella — la consulta res[22] se
  // trajo en el lote sin guardar su valor hasta que la
  // 1.39 (H-13) retiró también el cálculo del hueco 22.
  int _tarifaMes = 150; // v1.4.0: tarifa por cliente (base del entrenador)
  double _pagoEntrenadoresNeto =
      0; // post-1.15: neto a pagar (suma de la nómina, no bruto ×300)
  double _porRecoger = 0; // v1.3.3: pendiente por recoger (dueño)
  // 1.25 T07: el USD del pendiente (a entregar del entrenador /
  // por recoger del dueño) y el desglose por método del
  // «Cobrado hoy» del dueño: Home los omitía y había que
  // entrar al Dashboard o a Mi Turno para verlos.
  double _pendienteUsd = 0;
  double _cobradoHoyEf = 0;
  double _cobradoHoyTr = 0;
  double _cobradoHoy = 0;
  int _cumpleHoy = 0; // v1.3.3: chip de cumpleaños
  int _incidenciasAbiertas = 0; // v1.3.3: chip de incidencias
  int _avisosPendientes = 0; // v1.3.6 (Argón, diseño): contador del botón
  // de WhatsApp (solo dueño).
  // v1.19 (bandeja): visible si el dueño o con permiso otorgado;
  // el badge cuenta las solicitudes pendientes del espejo.
  // v1.8.0: señal de atención del dueño (reportes Plus).
  // Solo dueño; la rellena el segundo pase de
  // _cargar (_cargarAtencionDueno). Sin conexión queda en 0 = sin
  // señal, como las filas del Panel.
  SenalAtencion _atencion = const SenalAtencion();
  int _atencionGen = 0;
  // 1.29 (Oleada 5, FB-12): buzón del dueño — reservas,
  // adelantos y rellenos por responder, contados en
  // segundo pase SOLO con datos locales (ver
  // _cargarBuzonDueno). Solo dueño.
  ConteoBuzon _buzon = const ConteoBuzon();
  int _buzonGen = 0;
  StreamSubscription? _sub;
  final _auth = AuthService();

  /// Evita recargas simultáneas de _cargar().
  bool _cargando = false;

  /// Yunque 2.34 (B-3): la última carga del Mostrador falló
  /// (p. ej. la base local no abrió). Sin esta bandera la
  /// pantalla pintaba un gimnasio en cero y «al día» sin
  /// nombrar el fallo; con ella, el Mostrador abre con el
  /// banner de base no disponible hasta que una carga salga
  /// bien.
  bool _falloCarga = false;

  // 1.39 (Argón M1-02): contador de recargas de la
  // principal que la bandeja «Por Decidir» escucha (su
  // refrescoTick): sube al final de cada carga buena y la
  // bandeja relee sus fuentes, en vez de quedarse con la
  // foto del arranque toda la sesión.
  int _tickPorDecidir = 0;

  // 1.39 (Argón M1-03): lecturas que fallaron en la última
  // carga — la cifra que se enseña es la última buena, no
  // un cero verificado, y la pantalla lo dice.
  bool _pagaronMesSinLeer = false;
  bool _incidenciasSinVerificar = false;
  bool _turnoSinLeer = false;
  // 1.39 (Hydrogen H-07, adjudicado): el neto de nómina
  // (res[18]) era la única lectura del lote cuyo null se
  // conservaba EN SILENCIO, sin bandera: su fila enseñaba
  // la cifra vieja (o el 0 inicial) como si fuera fresca.
  bool _pagoEntrenadoresNetoSinLeer = false;

  // 1.39 (Argón M1-08): generación del aviso de fallo de
  // sync — un resultado tardío de getAvisoFalloSync no
  // puede resucitar un error que un idle posterior ya
  // resolvió.
  int _genFalloSync = 0;

  /// Panel B2 (Alta): una recarga forzada que llega con otra
  /// carga en curso queda pendiente aquí y se ejecuta al
  /// terminar la actual — no se descarta.
  bool _refreshForzadoPendiente = false;

  /// 1.23 (B2, diseño de Argón): nivel activo de la Home —
  /// 0 = «Hoy» (operación inmediata), 1 = «Módulos»
  /// (herramientas). Vive en el State (H-03): ningún setState
  /// de fondo devuelve al usuario al nivel 1 ni le pierde el
  /// sitio.
  /// 1.32: el pilar activo de la cáscara de 4 pilares y
  /// los ya visitados (IndexedStack perezoso: un pilar
  /// nace al primer toque y nunca se destruye, para no
  /// perder su estado ni su scroll — PageStorageKey).
  int _pilarActivo = 0;

  /// 1.35 (UI-22): la fila de identidad de la cabecera
  /// se pliega al bajar por un pilar (histéresis 140/60
  /// dp para que no parpadee en el borde) y se despliega
  /// al volver arriba. La píldora de sync nunca se
  /// pliega.
  bool _cabeceraPlegada = false;

  /// SL-X2 (G01-10): hay desplazamiento en el pilar activo
  /// (lo alimenta el mismo sensor que pliega la cabecera):
  /// la CabeceraMarco lo recibe para crecer su sombra.
  bool _cabeceraConScroll = false;

  bool _alDesplazar(ScrollNotification n) {
    if (n is ScrollUpdateNotification &&
        n.metrics.axis == Axis.vertical) {
      final p = n.metrics.pixels;
      if (p > 140 && !_cabeceraPlegada) {
        setState(() => _cabeceraPlegada = true);
      } else if (p < 60 && _cabeceraPlegada) {
        setState(() => _cabeceraPlegada = false);
      }
      // SL-X2 (G01-10): el estado de scroll de la cabecera
      // (solo este cableado: la sombra vive en marco.dart).
      final hayScroll = p > 0;
      if (hayScroll != _cabeceraConScroll) {
        setState(() => _cabeceraConScroll = hayScroll);
      }
    }
    return false;
  }
  final Set<int> _pilaresVisitados = {0};

  /// 1.34 Campo 2 (P-2): cuerpos de pilar memoizados.
  /// Antes, cada fin de sync (idle) recargaba Home y su
  /// build reconstruía los CUATRO pilares del
  /// IndexedStack, aunque tres no se veían. Ahora el
  /// build reutiliza la MISMA instancia de widget para
  /// cada pilar inactivo (Flutter ni entra en su build)
  /// y solo el visible se construye fresco, con los
  /// datos ya cargados.
  /// 1.39 (Hydrogen H-13, adjudicado): la marca de
  /// suciedad _pilaresSucios se retira — era estado
  /// write-only: se escribía al idle y se limpiaba al
  /// mostrar, pero ninguna decisión la leía (el activo
  /// se construye fresco siempre y el inactivo devuelve
  /// la caché siempre). Estado muerto mantenido en dos
  /// sitios.
  final Map<int, Widget> _cuerpoPilarCache = {};

  Widget _pilarParaMostrar(int i, bool esDueno) {
    if (i == _pilarActivo) {
      final w = _cuerpoPilar(i, esDueno);
      _cuerpoPilarCache[i] = w;
      return w;
    }
    final cache = _cuerpoPilarCache[i];
    if (cache != null) return cache;
    final w = _cuerpoPilar(i, esDueno);
    _cuerpoPilarCache[i] = w;
    return w;
  }

  /// 1.26.1 (scroll, veredicto de Argón): el controlador de
  /// scroll vive en el State — nunca se recrea en build — y
  /// cada nivel recuerda su propio offset. Antes la Home era
  /// un SingleChildScrollView ansioso: cada _cargar por sync
  /// reconstruía la columna entera y mataba el impulso del
  /// gesto a mitad de camino (el «a veces no me deja subir»
  /// de Jc). Ahora la vista es un ListView.builder por
  /// secciones con RepaintBoundary, espejo del arreglo de
  /// Inicio en Clientes 0.16.
  final ScrollController _scrollCtrl = ScrollController();

  /// 1.35 (M-7): el Dock del Mostrador se recoge al bajar
  /// (deja leer la portada entera) y reaparece al subir o
  /// al volver arriba. Lo mueve SOLO el scroll del
  /// Mostrador (su propio controlador), con la misma
  /// histéresis de la cabecera (140/60).
  bool _dockVisible = true;
  double _ultimoOffsetMostrador = 0;

  void _alMoverMostrador() {
    if (!_scrollCtrl.hasClients) return;
    final off = _scrollCtrl.offset;
    final delta = off - _ultimoOffsetMostrador;
    _ultimoOffsetMostrador = off;
    if ((off < 60 || delta < -4) && !_dockVisible) {
      setState(() => _dockVisible = true);
    } else if (off > 140 && delta > 4 && _dockVisible) {
      setState(() => _dockVisible = false);
    }
  }

  /// Cambia de nivel guardando el offset del saliente y
  /// restaurando el del entrante tras el frame (condición 1
  /// de Argón: la posición nunca se reinicia por un rebuild).
  void _seleccionarPilar(int i) {
    if (i == _pilarActivo) return;
    setState(() {
      _pilarActivo = i;
      _pilaresVisitados.add(i);
      // 1.35 (M-7): al cambiar de pilar, el Dock vuelve.
      _dockVisible = true;
      // 1.39 (GC-05): la cabecera también vuelve desplegada:
      // el plegado era del pilar saliente y el entrante no
      // siempre emite scroll que lo reevalúe (un pilar sin
      // scroll quedaba sin nombre ni rol para siempre).
      _cabeceraPlegada = false;
      _cabeceraConScroll = false;
    });
    if (MarcoNav.pilar.value != i) MarcoNav.pilar.value = i;
    // ARGON-RESTO-B (B6): al volver al pilar principal,
    // los datos de la puerta «Datos para transferir» se
    // releen (pudieron editarse en el Pilar Negocio en
    // esta misma sesión).
    if (i == 0) {
      _leerDatosTransferencia().then((_) {
        if (mounted) setState(() {});
      });
    }
  }

  /// Saltos externos al marco (lupa, Por Decidir, Pulso):
  /// el ValueNotifier manda y la cáscara obedece.
  void _oigoMarco() {
    if (!mounted) return;
    _seleccionarPilar(MarcoNav.pilar.value);
  }

  /// Evita apilar el diálogo de suspendido (Argón).
  bool _mostrandoDialogoSuspendido = false;

  /// 1.28 (M5-A7/R1M5-H2): evita apilar pantallas de
  /// bloqueo por PIN (mismo patrón que el diálogo de
  /// suspendido): dos «resumed» seguidos —o el arranque
  /// más un resumed— empujaban dos PinLockScreen y al
  /// desbloquear una quedaba la otra debajo pidiendo el
  /// PIN otra vez.
  bool _pinEnPantalla = false;

  /// 1.39 (Argón H-04): el arranque en frío está «en
  /// revisión de bloqueo» hasta que la revisión local
  /// termina. Nace en true CON el State — desde el
  /// primer frame, antes de que la secuencia de arranque
  /// corra — y lo levanta [_dialogosDeArranque] al
  /// terminar la revisión. Mientras tanto: la principal
  /// va VELADA (ni se ve ni se toca, ver build), el Dock
  /// no se monta, un `paused` NO sella actividad (ver
  /// [debeSellarActividad]) y un `resumed` no presenta
  /// diálogos previos al candado.
  bool _veloArranque = true;

  /// 1.29 (Oleada 2, D-B2-04): guarda anti-doble-corrida
  /// de la verificación de cierres automáticos: el
  /// arranque y un «resumed» inmediato (o dos «resumed»
  /// seguidos) no pueden correrla a la vez ni apilar el
  /// diálogo informativo.
  bool _verificandoCierres = false;

  /// v1.3.9 Sprint 4 (#9): verifica cierres automáticos pendientes.
  Future<void> _verificarCierresAuto() async {
    if (_verificandoCierres) return;
    _verificandoCierres = true;
    try {
      await _verificarCierresAutoReal();
    } finally {
      _verificandoCierres = false;
    }
  }

  Future<void> _verificarCierresAutoReal() async {
    // 1.36 H-B3 (136-817): el barrido devuelve resultado
    // (estado/motivo/turnoIds); el diálogo solo sale si de
    // verdad se cerró algo.
    final resultado = await verificarCierresAutomaticos();
    final ejecuto = resultado.turnoIds.isNotEmpty;
    if (ejecuto && mounted) {
      // Mostrar diálogo informativo.
      // 1.35 (UI-12, oleada 1): con el diálogo de la casa.
      // ARGON-138 P2-M2: el diálogo se ESPERA — la
      // secuencia de arranque no presenta el siguiente
      // hasta que este se cierra (y la guarda
      // _verificandoCierres queda arriba mientras tanto,
      // que es su trabajo).
      await showDialog(
        context: context,
        builder: (ctx) => DialogoApp(
          titulo: 'Cierre automático',
          contenido: const Text(
            'El turno anterior había quedado abierto y se cerró '
            'automáticamente por horario.',
          ),
          acciones: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Todo en orden'),
            ),
          ],
        ),
      );
      // H-01 (Argón): tras un cierre automático los datos
      // cambiaron; la recarga salta la caché de 30 s.
      _cargar(forceRefresh: true);
    }
  }

  /// v1.3.9 Sprint 1 (#14): carga permisos y verifica si está suspendido.
  /// v1.4.4: se distingue «sin habilitar» (la cuenta no tiene fila
  /// de permisos: nadie la activó aún) de «suspendido» (tiene fila
  /// y está desactivada). Antes ambos casos decían «suspendido» y,
  /// peor, el cierre de sesión no expulsaba de la app (la raíz
  /// decidía Inicio/Login una sola vez); con RaizSesion el
  /// signOut de estos diálogos sí saca al usuario a Login.
  Future<void> _verificarPermisos() async {
    await PermisosEntrenador().cargar();
    if (!mounted || _mostrandoDialogoSuspendido) return;
    // 1.36 H-B1 (136-330): repintar con los permisos ya
    // frescos — los accesos por permiso nacen con el valor
    // nuevo sin esperar a otra recarga.
    setState(() {});
    final permisos = PermisosEntrenador();
    if (!permisos.estaSuspendido && !permisos.sinHabilitar) return;
    _mostrandoDialogoSuspendido = true;
    final suspendido = permisos.estaSuspendido;
    // C-3 (cierre 1.23): el «Entendido» de este diálogo cierra
    // la sesión y AuthService.signOut PURGA el material local
    // sin subir. Las demás salidas con UI muestran el aviso
    // previo (cierre_sesion.dart); esta lo omitía. Se calcula
    // ANTES de mostrar el diálogo y se incorpora a su texto.
    final aviso = await avisoPerdidaAlCerrarSesion();
    if (!mounted) {
      _mostrandoDialogoSuspendido = false;
      return;
    }
    showDialog(
      context: context,
      barrierDismissible: false,
      // 1.35 (UI-12, oleada 1): con el diálogo de la casa.
      builder: (ctx) => DialogoApp(
        titulo: suspendido
            ? 'Acceso suspendido'
            : 'Cuenta no habilitada',
        contenido: Text((suspendido
                ? 'Tu acceso fue suspendido por el administrador. '
                    'Contacta a Julio Cesar.'
                : 'Tu cuenta todavía no fue habilitada por el '
                    'administrador. Avisa a Julio César para que la '
                    'active.') +
            (aviso == null ? '' : '\n\n$aviso')),
        acciones: [
          TextButton(
            onPressed: () {
              Navigator.pop(ctx);
              AuthService().signOut();
            },
            child: const Text('Entendido'),
          ),
        ],
      ),
    );
  }

  /// v1.3.0 (Gemini): caché en memoria 30s para evitar recargas
  /// al volver del background. Bypass con forceRefresh.
  DateTime? _lastFetch;

  /// Aviso "llevas +Xh sin subir" (item 10). Texto listo o null.
  String? _avisoSync;

  /// Último error de sincronización (item 11). Se limpia al sincronizar.
  String? _falloSync;

  /// 1.39 (GD-12): sello (avisoSyncTs de la foto) del
  /// aviso de fallo que el usuario descartó a mano: la
  /// siembra desde el error persistido no lo resucita en
  /// cada recarga; un fallo nuevo trae otro sello.
  DateTime? _falloSyncDescartadoTs;

  /// Nombre visible personalizado (item 5). Si no hay, se usa el de la cuenta.
  String? _nombreVisible;

  /// v1.3.3: turno actual del entrenador (abrir/cerrar turno).
  /// Cualquier estado (abierto/cerrado/incidencias): lo que se muestra.
  Map<String, dynamic>? _turnoActual;

  /// 1.35 (UI-23): línea de contexto del Mostrador («sábado
  /// 14 de noviembre · Turno de Duany hasta las 12:00»),
  /// compuesta al cargar con la resolución de turnos de la
  /// casa. Vacía hasta la primera carga: nunca se pinta un
  /// contexto inventado.
  String _lineaContexto = '';

  /// 1.38 (CAMPO-G16): los datos para transferir que
  /// enseña la puerta de la principal (solo lectura),
  /// leídos de los ajustes locales en cada _cargar — la
  /// MISMA fuente defensiva del cobro (dialogo_pago la
  /// lee de getAjustes al abrir): el espejo local del
  /// teléfono, que un pull vacío nunca borra. Sin
  /// tarjetas configuradas la puerta no se monta
  /// (regla de la casa: filas en cero no aparecen).
  Map<String, String> _datosTransferencia = const {};

  /// 1.38 (CAMPO-G16): el precio de transferencia de
  /// los ajustes, ya formateado, para la tarjeta de la
  /// puerta (el mismo valor que usa el cobro).
  String _montoTransferenciaTxt = '';

  /// VER-5 (aviso de versión): el veredicto suave de
  /// Gestión, calculado en local en cada _cargar con los
  /// umbrales de los ajustes (gestion_version_*) y la
  /// versión instalada. Null = mecanismo desarmado o
  /// instalada aún sin leer: ni banda ni ventana.
  VeredictoVersionGestion? _veredictoVersion;

  /// VER-5: ya hubo una sync buena en esta sesión — la
  /// ventana del aviso solo sale tras una sync (nunca
  /// sobre el primer pintado en frío).
  bool _syncOcurrioSesion = false;
  bool _ventanaVersionEnCurso = false;

  /// v1.3.3: turnos abiertos sin resolver (fecha/franja anteriores).
  /// Sección "Turnos pendientes" (auditoría ChatGPT #2).
  List<Map<String, dynamic>> _turnosPendientes = [];

  /// 1.28 (M3-A5): generación del estado de turno pintado. La
  /// reconciliación con el servidor corre EN SEGUNDO PLANO (su
  /// RPC puede tardar 12 s sin conexión: jamás se espera antes
  /// de pintar); al terminar refresca el turno SOLO si ninguna
  /// carga más nueva lo pintó ya.
  int _genTurno = 0;

  /// v1.3.3: evita dobles taps mientras se abre/cierra el turno.
  bool _procesandoTurno = false;

  // v1.3.3 (Argón): turnos de hoy sin reporte real (para el chip de
  // "Pulso del Día").
  List<String> _turnosSinReporte = [];
  // v1.3.6 (ítem 4, Jc): turnos sin reporte descartados por el usuario.
  // v1.3.9 (Bug 3, Argón): STATIC para que sobreviva en RAM aunque Home
  // se desmonte y reconstruya al navegar.
  // v1.6.0 (Jc): el descarte ahora es DURABLE por instancia: la clave
  // «sin_reporte:<fecha>:<turno>» (claveDescarteSinReporte) se persiste
  // en SharedPreferences y se recarga en _cargar; este set es solo el
  // espejo en memoria. Jamás oculta el turno del día siguiente.
  static final Set<String> _turnosSinReporteDescartados = {};

  /// Turnos sin reporte visibles (excluye los descartados, ya
  /// persistidos, de la instancia fecha+turno de hoy).
  /// D-17 (1.21): memoizado — build lo accede varias veces y
  /// antes filtraba la lista en cada acceso.
  /// AA2 H-3: la clave va por CONTENIDO (los nombres de turno y
  /// los descartes), no por conteos: con la misma longitud, un
  /// turno que sale y otro que entra dejaba en pantalla el
  /// nombre viejo durante toda la sesión.
  List<String>? _tsrvCache;
  String _tsrvClave = '';

  List<String> get _turnosSinReporteVisibles {
    final hoy = hoyHabanaIso();
    final descartes = _turnosSinReporteDescartados.toList()..sort();
    final clave =
        '$hoy|${_turnosSinReporte.join('~')}|${descartes.join('~')}';
    if (_tsrvCache == null || _tsrvClave != clave) {
      _tsrvClave = clave;
      _tsrvCache = _turnosSinReporte
          .where((t) => !_turnosSinReporteDescartados
              .contains(claveDescarteSinReporte(hoy, t)))
          .toList();
    }
    return _tsrvCache!;
  }

  /// v1.6.0: vuelca al set en memoria los descartes de HOY guardados
  /// en SharedPreferences y purga las claves de días anteriores
  /// (mismo patrón que la bandeja de WhatsApp). Solo prefs locales:
  /// sin red ni BD, y cualquier fallo deja el aviso visible.
  Future<void> _cargarDescartesSinReporte(String hoy) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      for (final k in prefs.getKeys()) {
        if (!k.startsWith('sin_reporte:')) continue;
        // Formato: sin_reporte:YYYY-MM-DD:turno
        final resto = k.substring('sin_reporte:'.length);
        if (resto.length < 10) continue;
        final fecha = resto.substring(0, 10);
        if (fecha.compareTo(hoy) < 0) {
          await prefs.remove(k);
        } else if (fecha == hoy && prefs.getBool(k) == true) {
          _turnosSinReporteDescartados.add(k);
        }
      }
    } catch (_) {}
  }

  /// v1.6.0: persiste el descarte de las instancias indicadas.
  /// Devuelve true solo si TODAS las escrituras completaron: el
  /// handler de la X espera esta confirmación ANTES de ocultar el
  /// aviso (si el proceso muriera a mitad de un guardado sin
  /// esperar, el descarte se perdía y el aviso resucitaba).
  Future<bool> _guardarDescartesSinReporte(List<String> claves) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      for (final k in claves) {
        await prefs.setBool(k, true);
      }
      return true;
    } catch (_) {
      return false;
    }
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    // 1.35 (M-7): el Dock escucha el scroll del Mostrador.
    _scrollCtrl.addListener(_alMoverMostrador);
    // 1.25 T30: siembra las franjas de turno desde la caché
    // del horario del gym (sin red): editar el horario mueve
    // los turnos; sin siembra mandan las constantes.
    sembrarFranjasDesdeCacheHorario();
    _cargarEstacion();
    _cargar();
    // 1.32: la cáscara escucha los saltos del marco (lupa,
    // Por Decidir, Pulso).
    MarcoNav.pilar.addListener(_oigoMarco);
    // ARGON-138 P2-M2: TODOS los diálogos del arranque
    // (permisos/suspensión, cierres automáticos, bloqueo
    // y curación del PIN, avisos del dueño, foto
    // recuperada y «Lo Nuevo») corren EN SERIE en una
    // sola secuencia tras el primer frame
    // (_dialogosDeArranque). Antes cada uno nacía en su
    // propio post-frame o directo en initState, sin
    // serializar: en el primer arranque en frío tras
    // actualizar se apilaban unos sobre otros — el
    // «Crear PIN rápido» de la autocuración sobre «Lo
    // Nuevo» o sobre el diálogo de suspensión, justo el
    // escenario de la pieza del PIN.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_dialogosDeArranque());
    });
    // Auto-actualiza contadores cuando termina una sincronización.
    // (item 11: avisa si la sincronización falla).
    _sub = SyncEngine.instance.statusStream.listen((s) async {
      if (!mounted) return;
      if (s.phase == SyncPhase.idle) {
        // 1.39 (Argón M1-08): el idle invalida cualquier
        // consulta de fallo en vuelo (guarda de
        // generación): su resultado tardío no puede
        // volver a pintar un error ya resuelto.
        final genIdle = ++_genFalloSync;
        // 1.39 (GD-12, pata Home): la foto idle trae el
        // error de corrida PERSISTIDO (avisoSyncCorto).
        // Si sigue vigente, el banner NO se apaga — y si
        // Home abrió en frío con él (la re-emisión tras
        // cada carga trae esta foto), se ENCIENDE aquí:
        // hasta hoy solo el evento en vivo lo encendía y
        // un arranque con el fallo ya persistido no
        // avisaba mientras la Cola estaba en rojo. El
        // banner solo se apaga cuando la foto ya no trae
        // error vigente (un ciclo bueno lo retiró de la
        // meta). El descarte manual del usuario se
        // recuerda por sello del aviso: no resucita en
        // cada recarga, pero un fallo NUEVO (otro sello)
        // sí vuelve a avisar.
        final avisoPersistido = s.avisoSyncCorto?.trim() ?? '';
        if (avisoPersistido.isEmpty) {
          if (mounted) setState(() => _falloSync = null);
        } else if (_falloSync == null &&
            (s.avisoSyncTs == null ||
                s.avisoSyncTs != _falloSyncDescartadoTs)) {
          final quiere =
              await PerfilService.instance.getAvisoFalloSync();
          if (quiere &&
              mounted &&
              genIdle == _genFalloSync &&
              _falloSync == null) {
            setState(() => _falloSync = avisoPersistido);
          }
        }
        // 1.34 Campo 2 (P-2): los pilares NO visibles no
        // se reconstruyen con esta recarga — su cuerpo
        // memoizado se reutiliza tal cual y el pilar se
        // construye fresco al activarse, con los datos ya
        // frescos (la marca de suciedad que lo anotaba se
        // retiró en la 1.39, H-13: nadie la leía).
        // H-01 (Argón): una sync que termina ES un cambio de
        // datos, no un evento pasivo: salta la caché de 30 s.
        // VER-5: esta sync habilita la ventana del aviso de
        // versión (nunca sale sobre el primer pintado).
        _syncOcurrioSesion = true;
        _cargar(forceRefresh: true);
      } else if (s.phase == SyncPhase.error) {
        final gen = ++_genFalloSync;
        final quiere =
            await PerfilService.instance.getAvisoFalloSync();
        // 1.39 (Argón M1-08): si durante la espera llegó un
        // idle (la sync se recuperó), esta foto del error
        // ya no manda.
        if (quiere && mounted && gen == _genFalloSync) {
          setState(() => _falloSync =
              s.lastError?.mensaje ?? 'Error de sincronización');
        }
      }
    });
    // («Lo Nuevo» y el bloqueo/curación al abrir corren
    // dentro de la secuencia serie _dialogosDeArranque,
    // enganchada arriba: ARGON-138 P2-M2. El bloqueo
    // sigue revisando la inactividad ANTES de sellar
    // actividad, para que el PIN también aplique en
    // arranque en frío.)
    // Sincronización silenciosa (v1.0.7): si hay pendientes al abrir la app,
    // intenta subirlos en segundo plano sin molestar al usuario.
    _syncSilencioso();
  }

  /// Intenta sincronizar en silencio si hay operaciones pendientes.
  /// No muestra diálogos ni errores; solo lo intenta.
  /// (item 12: se puede desactivar en Ajustes).
  Future<void> _syncSilencioso() async {
    try {
      final auto =
          await PerfilService.instance.getAutoSync();
      if (!auto) return;
      final pendientes = await LocalDb.instance.countPendingOps();
      if (pendientes > 0 && mounted) {
        // Espera un poco para no bloquear el inicio
        await Future.delayed(const Duration(seconds: 3));
        if (mounted) {
          await SyncEngine.instance.push();
        }
      }
    } catch (_) {
      // Silencioso: si falla, el usuario sincroniza manualmente
    }
  }

  @override
  void dispose() {
    MarcoNav.pilar.removeListener(_oigoMarco);
    WidgetsBinding.instance.removeObserver(this);
    _sub?.cancel();
    _scrollCtrl.dispose();
    super.dispose();
  }

  /// Bloqueo automático con PIN al volver a la app (item 14).
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // v1.3.9 Sprint 1 (#14): re-verificar al volver del background
    // 1.39 (Argón H-04): con el velo del arranque arriba,
    // la vuelta NO adelanta diálogos previos al candado:
    // permisos y cierres corren en su sitio de la
    // secuencia cuando la revisión termine; solo la
    // revisión de bloqueo puede correr durante la
    // ventana.
    if (state == AppLifecycleState.resumed && !_veloArranque) {
      _verificarPermisos();
    }
    // 1.37 (137-01 · G06-28): el sello se pone SOLO al
    // salir — ver selloActividadEn (el `inactive` de
    // retorno anulaba el bloqueo a sí mismo).
    // 1.38 (ARGON-137 A4): y NUNCA con el PIN en pantalla
    // — ver debeSellarActividad.
    // 1.39 (Argón H-04): ni durante la ventana del
    // arranque en frío — ver debeSellarActividad.
    if (debeSellarActividad(state,
        pinEnPantalla: _pinEnPantalla,
        arranquePendiente: _veloArranque)) {
      PerfilService.instance.setUltimaActividad(
          DateTime.now().millisecondsSinceEpoch);
    } else if (state == AppLifecycleState.resumed) {
      _revisarBloqueo();
      if (!_veloArranque) {
        // v1.3.3: refrescar el estado del turno al volver (pudo cambiar
        // la fecha/franja mientras la app estaba en background).
        _refrescarTurno();
        // 1.29 (Oleada 2, D-B2-04): el auto-cierre también
        // se verifica al VOLVER a la app, no solo al
        // arrancar: un turno que venció con la app en
        // segundo plano (o cerrada y reabierta sin reinicio
        // del proceso) quedaba abierto hasta el próximo
        // arranque en frío. La guarda de
        // _verificarCierresAuto evita la doble corrida si
        // el arranque y el resumed se pisan.
        _verificarCierresAuto();
      }
    }
  }

  /// v1.3.3: recarga solo el estado del turno (ligero, sin bypass de caché).
  /// Usa turnoVisible() (cualquier estado) para no volver a ofrecer
  /// "Abrir turno" tras cerrar (auditoría ChatGPT #1).
  ///
  /// 1.28 (M3-A5): pinta PRIMERO con el espejo local y dispara
  /// la reconciliación en segundo plano. Antes se esperaba
  /// `reconciliarTurnos()` — con su RPC de hasta 12 s — antes
  /// de leer el turno: sin conexión, el Home del entrenador
  /// tardaba eso en mostrar su turno (contra la regla
  /// offline-first de la casa: ninguna RPC con await antes de
  /// pintar).
  Future<void> _refrescarTurno() async {
    if (_auth.isOwner || !mounted) return;
    final gen = ++_genTurno;
    try {
      final t = await TurnoService.instance.turnoVisible();
      final pendientes =
          await TurnoService.instance.turnosSinResolver();
      final linea = await _computarLineaContexto(t);
      if (mounted && gen == _genTurno) {
        setState(() {
          _turnoActual = t;
          _turnosPendientes = pendientes;
          _lineaContexto = linea;
        });
      }
    } catch (_) {}
    _reconciliarTurnosEnFondo(gen);
  }

  /// 1.35 (UI-23): compone la línea de contexto del
  /// Mostrador con lecturas LOCALES (ajustes + espejos de
  /// aperturas/cierres, sin RPC: la regla offline-first de
  /// la casa) y la resolución única de turnos. Como en el
  /// hub de Turnos, el turno LOCAL del entrenador se
  /// superpone al espejo: su apertura viva cuenta aunque
  /// la sync aún no la traiga, y su cierre de hoy apaga la
  /// apertura del espejo. Si algo falla, la línea cae a la
  /// fecha con «Sin turno abierto»: jamás bloquea la
  /// carga ni inventa un nombre.
  Future<String> _computarLineaContexto(
      Map<String, dynamic>? turnoLocal) async {
    final ahora = ahoraHabana();
    try {
      final db = LocalDb.instance;
      final ajustes = await db.getAjustes();
      final patron = parsePatronTurnos(ajustes['horario_turnos']);
      final excepciones =
          parseExcepcionesTurnos(ajustes['horario_excepciones']);
      final hoyIso = isoFechaTurno(ahora);
      final apMirror = await db.allMirror('turnos_apertura');
      final cierres = [...await db.allMirror('turnos_cierre')];
      if (turnoLocal != null &&
          '${turnoLocal['fecha_turno']}' == hoyIso &&
          '${turnoLocal['estado']}'.startsWith('cerrado')) {
        cierres.add({
          'fecha': hoyIso,
          'turno': '${turnoLocal['turno']}',
          'entrenador_nombre': _auth.displayName,
          'telegram_id': _auth.telegramId,
        });
      }
      var aperturas = aperturasHoyConViva(
          aperturas: apMirror, cierres: cierres, fechaIso: hoyIso);
      if (turnoLocal != null) {
        final estado = '${turnoLocal['estado']}';
        if (estado == 'abierto_local' ||
            estado == 'abierto_sincronizado') {
          final en =
              DateTime.tryParse('${turnoLocal['hora_apertura'] ?? ''}');
          if (en != null) {
            final nombre = _auth.displayName;
            final cubre =
                '${turnoLocal['cubre_a'] ?? ''}'.trim();
            aperturas = [
              for (final a in aperturas)
                if (normalizarNombreTurno(a.nombre) !=
                    normalizarNombreTurno(nombre))
                  a,
              (
                nombre: nombre,
                aperturaEn: en,
                viva: true,
                cubreA: cubre.isEmpty ? null : cubre,
              ),
            ];
          }
        }
      }
      return lineaContextoMostrador(
        ahora: ahora,
        patron: patron,
        excepciones: excepciones,
        aperturas: aperturas,
      );
    } catch (_) {
      return lineaContextoMostrador(
        ahora: ahora,
        patron: const {},
        excepciones: const {},
        aperturas: const [],
      );
    }
  }

  /// 1.28 (M3-A5): reconciliación de turnos en segundo plano;
  /// al terminar, refresca el turno pintado si la generación
  /// [gen] sigue vigente (nadie pintó algo más nuevo) y la
  /// pantalla sigue montada.
  void _reconciliarTurnosEnFondo(int gen) {
    unawaited(TurnoService.instance.reconciliarTurnos().then((_) async {
      if (!mounted || gen != _genTurno) return;
      try {
        final t = await TurnoService.instance.turnoVisible();
        final pendientes =
            await TurnoService.instance.turnosSinResolver();
        if (mounted && gen == _genTurno) {
          setState(() {
            _turnoActual = t;
            _turnosPendientes = pendientes;
            // 1.39 (Argón M1-03c): la reconciliación SÍ
            // leyó: la marca de «sin leer» de la carga cae.
            _turnoSinLeer = false;
          });
        }
      } catch (_) {}
    }).catchError((_) {}));
  }

  /// ARGON-138 P2-M2: la secuencia SERIE de diálogos del
  /// arranque en frío (enganchada una sola vez en
  /// initState). Cada paso espera a que el anterior
  /// termine de presentarse: ningún diálogo de arranque
  /// se apila sobre otro.
  ///
  /// 1.39 (Argón H-04): el CANDADO abre la secuencia. La
  /// revisión de bloqueo es solo lectura local (sin
  /// red): corre primero y, si toca bloquear, la
  /// pantalla del PIN es lo primero que se presenta —
  /// la revisión espera a que se cierre. Antes el orden
  /// era permisos (que espera la red: la RPC lleva
  /// timeout de 12 s) → cierres automáticos (cuyo
  /// diálogo ya se espera) → bloqueo, y durante toda
  /// esa ventana la principal quedaba visible y usable
  /// sin PIN, con el diálogo de cierre por delante del
  /// candado. Tras la revisión se levanta el velo del
  /// arranque y sigue la serie de siempre: el estado de
  /// la cuenta (si hay diálogo de suspensión o de
  /// cuenta no habilitada, la sesión se cierra al
  /// confirmarlo y no se presenta nada más), el aviso
  /// de cierre automático, la presentación de la
  /// curación del PIN, los avisos del dueño, la foto
  /// recuperada y, al final, «Lo Nuevo».
  Future<void> _dialogosDeArranque() async {
    await _arranqueBloqueo();
    // Revisión terminada (con o sin pantalla de PIN de
    // por medio): el velo del arranque se levanta — lo
    // que sigue ya no es la ventana ciega de H-04.
    if (mounted) setState(() => _veloArranque = false);
    if (!mounted) return;
    // v1.3.9 Sprint 1 (#14): cargar permisos y verificar
    // suspensión.
    await _verificarPermisos();
    if (!mounted || _mostrandoDialogoSuspendido) return;
    // v1.3.9 Sprint 4 (#9): verificar cierres automáticos.
    await _verificarCierresAuto();
    if (!mounted) return;
    await _presentarCuracionPendiente();
    if (!mounted) return;
    // v1.12.0 (F4): avisos del dueño al montar.
    await _mostrarAvisosDueno();
    if (!mounted) return;
    // Compuerta 5: la foto recuperada del selector.
    await _ofrecerFotoRecuperada();
    if (!mounted) return;
    // "Lo Nuevo" una vez tras actualizar (punto 46).
    await mostrarNovedadesSiHay(context);
  }

  /// 1.39 (Argón H-04): la revisión de bloqueo del
  /// arranque en frío, SOLA: autocura el PIN malformado
  /// y revisa la inactividad (lo que ya hace
  /// [_revisarBloqueo] con `alAbrir`). Solo lectura
  /// local, sin red: por eso puede abrir la secuencia.
  /// La presentación del «crear PIN» de la curación NO
  /// va aquí: va tras permisos/cierres (ver
  /// [_presentarCuracionPendiente]).
  Future<void> _arranqueBloqueo() async {
    // ARGON-138 P2-B2: la cadena va guardada — un fallo
    // no puede quedar como error asíncrono sin rastro
    // en el arranque (la revisión de bloqueo ya se
    // guarda a sí misma y su respaldo es fail-closed;
    // esto cubre el resto del paso).
    try {
      await _revisarBloqueo(alAbrir: true);
    } catch (e) {
      AppLog.error('home', 'arranque_curacion_fallo', d: '$e');
    }
  }

  /// 1.38: si la autocuración del arranque dejó su
  /// marca, presentación del diálogo de crear el PIN
  /// nuevo en el acto. La marca se consume al presentar:
  /// se ofrece una sola vez. Sin marca no hay nada que
  /// presentar y el arranque es el de siempre.
  /// 1.39 (Argón H-04): la presentación va DESPUÉS de
  /// permisos y cierres automáticos — es un diálogo más
  /// de la serie, no el candado — para que una cuenta
  /// suspendida cierre la sesión sin que el «crear PIN»
  /// se le adelante.
  Future<void> _presentarCuracionPendiente() async {
    // ARGON-138 P2-B2: también la presentación va
    // guardada, con el mismo rastro.
    try {
      final pendiente =
          await PerfilService.instance.pinCuracionPendiente();
      if (!pendiente || !mounted) return;
      await PerfilService.instance.consumirPinCuracionPendiente();
      if (!mounted) return;
      await mostrarCrearPinTrasCuracion(context);
    } catch (e) {
      AppLog.error('home', 'arranque_curacion_fallo', d: '$e');
    }
  }

  Future<void> _revisarBloqueo({bool alAbrir = false}) async {
    try {
      // 1.38: la autocuración del PIN malformado va
      // PRIMERO, antes de leer el hash: si el guardado es
      // el literal roto de la 1.35/1.36, se descarta como
      // «sin PIN» y esta revisión ya no puede empujar la
      // pantalla de bloqueo sobre él (la trampa de la
      // 1.37: bloqueo sin salida salvo cerrar la sesión).
      await PerfilService.instance.autocurarPinDanado();
      final minutos =
          await PerfilService.instance.getBloqueoMinutos();
      if (minutos <= 0) {
        if (alAbrir) await _sellarActividad();
        return;
      }
      final pin =
          await PerfilService.instance.getPinHash();
      if (pin == null) {
        if (alAbrir) await _sellarActividad();
        return;
      }
      final ultima =
          await PerfilService.instance.getUltimaActividad();
      if (ultima <= 0) {
        if (alAbrir) await _sellarActividad();
        return;
      }
      final transcurridos = ahoraUtcReal()
          .difference(
              DateTime.fromMillisecondsSinceEpoch(ultima, isUtc: true))
          .inMinutes;
      // Argón Acceso #7: un transcurrido NEGATIVO significa que
      // el reloj del teléfono se atrasó tras sellar la actividad:
      // se bloquea igual (fail-closed), no se regala la sesión.
      if ((transcurridos < 0 || transcurridos >= minutos) &&
          mounted &&
          !_pinEnPantalla) {
        // 1.28 (M5-A7/R1M5-H2): guarda síncrona ANTES del
        // push (check-and-set): una sola pantalla de
        // bloqueo a la vez; se libera al cerrarse.
        _pinEnPantalla = true;
        try {
          await Navigator.of(context).push(
            RutaIron(
              builder: (_) => const PinLockScreen(),
              fullscreenDialog: true,
            ),
          );
        } finally {
          _pinEnPantalla = false;
        }
      }
      // Al abrir, sellar actividad después de revisar (el PIN ya sella
      // al validarse; esto cubre el caso donde no hizo falta bloquear).
      // 1.39 (Argón H-04): si el bloqueo lo está mostrando
      // OTRA revisión concurrente (un `resumed` que se
      // adelantó a la del arranque), esta NO sella: con
      // el PIN en pantalla no hay actividad que sellar
      // (la misma regla de A4 para el `paused`) — sellar
      // aquí renovaría la ventana de inactividad bajo un
      // PIN aún sin resolver, y un cierre del proceso en
      // ese instante reabriría sin bloqueo dentro del
      // plazo.
      if (alAbrir && !_pinEnPantalla) await _sellarActividad();
    } catch (e) {
      // 1.37 (137-02 · G06-29): FAIL-CLOSED con rastro.
      // Antes el catch era vacío: si la revisión lanzaba
      // (p. ej. una lectura de preferencias dañada), no
      // bloqueaba NI dejaba registro — la sesión quedaba
      // abierta en silencio. Ahora el fallo se anota en
      // la bitácora y se intenta el bloqueo por la vía
      // mínima, sin fiarse de las lecturas que fallaron.
      AppLog.error('home', 'revisar_bloqueo_fallo', d: '$e');
      await _bloquearTrasFalloRevision();
    }
  }

  /// 1.37 (137-02): bloqueo de respaldo cuando la revisión
  /// normal de [_revisarBloqueo] lanzó. Solo lee el hash
  /// del PIN (la lectura más simple): sin PIN no hay nada
  /// que bloquear; con PIN, la pantalla de bloqueo manda.
  /// Si también esta vía falla, se anota y se traga: ya no
  /// queda más camino, pero el rastro queda dos veces.
  Future<void> _bloquearTrasFalloRevision() async {
    try {
      // 1.38: también aquí la autocuración manda antes de
      // leer el hash: la vía de respaldo no puede empujar
      // el bloqueo sobre un guardado malformado que la
      // revisión normal ya habría descartado.
      await PerfilService.instance.autocurarPinDanado();
      final pin = await PerfilService.instance.getPinHash();
      if (pin == null || !mounted || _pinEnPantalla) return;
      _pinEnPantalla = true;
      try {
        await Navigator.of(context).push(
          RutaIron(
            builder: (_) => const PinLockScreen(),
            fullscreenDialog: true,
          ),
        );
      } finally {
        _pinEnPantalla = false;
      }
    } catch (e) {
      AppLog.error('home', 'bloqueo_tras_fallo_fallo', d: '$e');
    }
  }

  Future<void> _sellarActividad() =>
      PerfilService.instance.setUltimaActividad(
          DateTime.now().millisecondsSinceEpoch);

  /// v1.3.3: cuenta incidencias abiertas (no resueltas) del espejo
  /// más las locales aún no sincronizadas.
  /// 1.39 (Argón M1-03b): devuelve null si la lectura FALLÓ —
  /// el llamador conserva la última cifra buena y marca la
  /// fuente «sin verificar», en vez de presentar el fallo
  /// como un «sin incidencias» verificado.
  Future<int?> _contarIncidenciasAbiertas() async {
    try {
      // v1.3.3 (Argón): deduplicar por id con prioridad a incidencias_local
      // sobre incidencias_mirror (igual que ListaIncidenciasScreen._cargar).
      // Sin esto, una incidencia editada/resuelta en local se cuenta doble
      // o como abierta aunque ya esté resuelta.
      final db = await LocalDb.instance.db;
      final localRows = await db.query('incidencias_local');
      final localIds =
          localRows.map((r) => '${r['id']}').toSet();
      final List<Map<String, dynamic>> mirrorRows;
      if (localIds.isEmpty) {
        mirrorRows = await db.query('incidencias_mirror');
      } else {
        final ph =
            List.filled(localIds.length, '?').join(',');
        mirrorRows = await db.query(
          'incidencias_mirror',
          where: 'id NOT IN ($ph)',
          whereArgs: localIds.toList(),
        );
      }
      var n = 0;
      // Argón Clientes #8: las incidencias PRIVADAS del dueño
      // no cuentan en el badge de un entrenador (su lista las
      // filtra y salía vacía contra un badge de 2). Misma
      // regla que incidenciasRelacionadas(soloCompartidas:).
      final soloCompartidas = !AuthService().isAdmin;
      for (final i in [...localRows, ...mirrorRows]) {
        if ('${i['estado']}' == 'resuelta') continue;
        if (soloCompartidas && '${i['visibilidad']}' == 'privada') {
          continue;
        }
        n++;
      }
      return n;
    } catch (_) {
      return null;
    }
  }

  Future<void> _cargar({bool forceRefresh = false}) async {
    // v1.3.0 (Gemini): caché 30s, bypass en pull-to-refresh.
    // H-01 (Argón, 1.23): la caché SOLO frena eventos pasivos;
    // volver de una pantalla de acción, una sync terminada o un
    // cierre automático llaman con forceRefresh: true y nunca
    // ven contadores viejos. La diferencia se mide entre
    // instantes UTC (H-05), no con el reloj local crudo.
    if (!forceRefresh && _lastFetch != null) {
      final diff =
          ahoraUtcReal().difference(_lastFetch!).inSeconds;
      // 1.39 (Argón M1-08): la ventana es [0, 30) — una
      // diferencia NEGATIVA (el reloj del teléfono
      // retrocedió) no es «fresco»: es «no se sabe», y la
      // carga pasiva corre.
      if (diff >= 0 && diff < 30) return;
    }
    if (_cargando) {
      // La forzada no se pierde: se anota y corre al terminar
      // la carga actual (ver el finally). La pasiva sí se
      // descarta, como siempre.
      if (forceRefresh) _refreshForzadoPendiente = true;
      return;
    }
    _cargando = true;
    try {
      // 1.38 (CAMPO-G16): los datos para transferir de
      // la puerta de la principal, de los ajustes
      // locales (la lectura vive en
      // _leerDatosTransferencia: la comparten la carga,
      // la apertura de la puerta y el regreso al pilar).
      await _leerDatosTransferencia();
      // VER-5: el veredicto de versión se reevalúa con
      // los ajustes ya frescos de esta carga (defensivo:
      // su fallo no tumba la carga de la principal).
      // INT-GESTION (2026-11-27): SIN await — el veredicto
      // es cosmético (banda/ventana) y aplica su resultado
      // con setState al aterrizar; esperarlo serializaba la
      // carga tras su lectura de ajustes y, en el entorno
      // de tests, su hueco dejaba la siguiente lectura del
      // espejo (_computarLineaContexto) detrás de la
      // transacción del pull hasta agotar el candado
      // (cazado por e1_g1_navegacion_tira: pasa en la base,
      // caía solo con este frente; con la llamada fuera de
      // la cadena de la carga, +4 en ~1 min).
      unawaited(_evaluarVersionGestion());
      // 1.39 (G-F-06): UNA lectura del padrón activo compartida
      // por los cálculos que la aceptan (vencenHoy, atrasados ×2
      // y el anillo de activos), en vez de releerla ~4 veces por
      // carga. avisosWhatsappHoy NO la recibe: su foto excluye
      // las cuentas de prueba (esClienteDePrueba) y esta no —
      // compartirla cambiaría su semántica; clientesActivos()
      // como futuro tampoco, porque su resultado ES la foto y
      // aquí se deriva de la misma lectura sin releer.
      final activosPre = await clientesActivos();
      // Lecturas independientes en paralelo (no secuenciales).
      final res = await Future.wait([
        vencenHoy(activosPre: activosPre), // 0
        atrasados(masDe30: false, activosPre: activosPre), // 1
        atrasados(masDe30: true, activosPre: activosPre), // 2
        pendienteEntrega(_auth.telegramId), // 3
        LocalDb.instance.countPendingOps(), // 4
        SyncEngine.instance.detalle(), // 5
        // 6: hueco retirado en la 1.39 (Hydrogen H-13,
        // adjudicado) — aquí corría actividadNoLeidas() en
        // cada carga y su resultado no se leía en ninguna
        // parte (no existe res[6] fuera de este índice):
        // leía SharedPreferences, getMeta y, para no-dueño,
        // el espejo entero de clientes, para nada. El hueco
        // se conserva para no mover los índices 7-23, como
        // los huecos 11 y 21.
        Future.value(0), // 6
        PerfilService.instance.getNombreVisible(), // 7
        cobradoHoyPorMetodo(), // 8
        PerfilService.instance.getRecordatorioSync(), // 9
        PerfilService.instance.getHorasAviso(), // 10
        // 11: hueco retirado en la 1.23 — aquí bajaba el feed de
        // actividad por actor para la alerta de «sin actividad
        // +12h», muerta desde la v1.3.3 (la sustituyó turnos sin
        // reporte) pero aún calculada en cada carga (H-05). El
        // hueco se conserva para no mover los índices 12-18.
        Future.value(<String, DateTime>{}), // 11
        _auth.isOwner
            ? pendienteRecoger(excluirTelegramId: _auth.telegramId)
            : Future.value(0.0), // 12
        cumpleanosProximos(dias: 0), // 13
        _contarIncidenciasAbiertas(), // 14
        // v1.3.6 (Argón, diseño): contador del botón de WhatsApp.
        _auth.isOwner
            ? avisosWhatsappHoy().then((l) => l
                // 1.25 T116 (F1-08): el contador promete
                // «avisos de hoy»: fuera los recibos de pagos
                // ya cobrados, que la lista también trae.
                .where((a) => a['tipo'] != 'recibo')
                .length)
            : Future.value(0), // 15
        // v1.4.0: Estadísticas Rápidas — clientes que pagaron el mes
        // (misma definición que la nómina: NominaCalc) y tarifa vigente.
        // 1.39 (Argón M1-03a): la variante SEGURA — un fallo
        // de lectura llega como null («no leído») y la carga
        // conserva la última cifra buena, en vez del 0 que
        // la variante simple devuelve ante un error
        // (indistinguible del «nadie pagó» real).
        NominaCalc.clientesQuePagaronElMesSeguro(
            hoyHabanaIso().substring(0, 7)), // 16
        PerfilService.instance.getPagoEntrenador(), // 17
        // post-1.15: neto a pagar a entrenadores (solo dueño;
        // null si no se pudo calcular: se conserva el anterior).
        _auth.isOwner
            ? totalNetoNominaMes(hoyHabanaIso().substring(0, 7))
            : Future.value(null), // 18
        // 1.25 T07: el USD del pendiente según el rol.
        _auth.isOwner
            ? pendienteRecogerUsd(
                excluirTelegramId: _auth.telegramId)
            : pendienteEntregaUsd(_auth.telegramId), // 19
        // 1.25 T43: activos para el anillo «pagaron el mes».
        // 1.39 (G-F-06): sale de la foto compartida, sin releer.
        // 1.39 (Argón M1-05): el denominador sale del
        // universo COBRABLE de la foto (sin cuentas de
        // prueba ni Cuentas a la Casa), el mismo del que
        // puede salir el numerador — no el padrón crudo.
        Future.value(conteoActivosCobrables(activosPre)), // 20
        // 1.25 T45: serie de 7 días para el mini-gráfico.
        // ARGON-138 P1-B1: la gráfica salió de la principal
        // (1.38) y el resultado se descartaba — pero la
        // CONSULTA seguía corriendo en cada carga del
        // dueño. El hueco del lote se conserva (no mover
        // los índices del resto) con un valor vacío, sin
        // tocar SQLite.
        Future.value(const <Map<String, dynamic>>[]), // 21
        // 22: hueco retirado en la 1.39 (Hydrogen H-13,
        // adjudicado) — aquí se calculaba conteosDeBuscar
        // sobre TODO el padrón filtrado en cada carga (el
        // Future.value no lo hacía perezoso: el argumento
        // se evaluaba igual) y su resultado jamás se
        // guardaba: el campo que lo consumía se jubiló en
        // la 1.35 (M-2). El «al día» del Directorio lo sigue
        // calculando su propia pantalla. El hueco se
        // conserva para no mover el índice 23, como los
        // huecos 6, 11 y 21.
        Future.value(0), // 22
        // 1.36 H-C1 (136-331): marca de la op pendiente más
        // vieja — referencia del aviso de antigüedad cuando
        // nunca hubo un push que la ancle.
        LocalDb.instance.creadaTsOpPendienteMasVieja(), // 23
      ]);
      // Cliente protegido (2026-10-26, Protegido 2 H6): los
      // contadores de la principal no cuentan protegidos para un
      // no-dueño (esVistaProtegida ya es owner-safe: al dueño no
      // le quita nada). Se filtra aquí, en la vista, no en los
      // helpers de negocio, para no dejar al dueño sin alertas.
      final v = (res[0] as List)
          .where((c) => !esVistaProtegida(c as Map<String, dynamic>))
          .toList();
      final a = (res[1] as List)
          .where((c) => !esVistaProtegida(c as Map<String, dynamic>))
          .toList();
      final a30 = (res[2] as List)
          .where((c) => !esVistaProtegida(c as Map<String, dynamic>))
          .toList();
      final p = res[3] as double;
      final porSubir = res[4] as int;
      final det = res[5] as dynamic;
      final nombreVisible = res[7] as String?;
      final cobrado = res[8] as Map<String, double>;
      final quiereAviso = res[9] as bool;
      final horasUmbral = res[10] as int;
      final porRecoger = res[12] as double;
      // Cliente protegido (2026-10-26, Protegido 2 H6): igual que
      // los vencimientos, los cumpleaños de hoy no cuentan
      // protegidos para un no-dueño.
      // 1.38: tampoco cuentan las cuentas del entorno de
      // prueba (esClienteDePrueba, decisión de Jc 2026-11-20).
      final cumple = (res[13] as List)
          .where((c) =>
              !esVistaProtegida(c as Map<String, dynamic>) &&
              !esClienteDePrueba(c))
          .toList();
      // 1.39 (Argón M1-03b): null = la lectura falló; la
      // carga conserva la última cifra buena y lo marca.
      final incidAbiertas = res[14] as int?;
      // v1.3.3 (Argón): turnos de hoy sin reporte real (solo dueño).
      // Antes el chip usaba _entrenadoresSinSync, que mide inactividad
      // de +24h en el feed, no turnos sin reporte.
      final turnosSinRep = _auth.isOwner
          ? await turnosSinReporte(
              hoyHabanaIso()) // v1.3.4 (Argón): fecha de negocio en La Habana
          : <String>[];
      // v1.6.0: recargar los descartes DURABLES del aviso (persisten
      // entre refrescos y reinicios; la detección no cambia).
      if (_auth.isOwner) {
        await _cargarDescartesSinReporte(hoyHabanaIso());
      }
      // (La alerta de entrenadores sin actividad del feed se
      // retiró en la 1.23: llevaba muerta desde la v1.3.3 y era
      // el último DateTime.now() crudo de la carga — H-05.)
      // v1.3.3: estado del turno del entrenador (abrir/cerrar turno).
      // turnoVisible() trae cualquier estado (no solo abierto) para
      // mostrar el chip correcto tras cerrar (auditoría ChatGPT #1).
      Map<String, dynamic>? turnoAct;
      List<Map<String, dynamic>> turnosPend = [];
      // 1.39 (Argón M1-03c): si la lectura del turno falla,
      // la carga conserva la última foto buena y lo marca
      // «sin leer» — la tarjeta no pinta una ausencia de
      // turno que no se verificó (el catch vacío anterior
      // dejaba turnoAct en null = «Abrir turno» falso).
      var turnoSinLeer = false;
      // 1.28 (M3-A5): la carga principal pinta el turno con el
      // espejo LOCAL; la reconciliación (RPC de hasta 12 s) se
      // dispara tras el setState, en segundo plano, y refresca
      // el turno al terminar si esta generación sigue vigente.
      final genTurnoCarga = ++_genTurno;
      if (!_auth.isOwner) {
        try {
          turnoAct = await TurnoService.instance.turnoVisible();
          turnosPend = await TurnoService.instance.turnosSinResolver();
        } catch (_) {
          turnoSinLeer = true;
          turnoAct = _turnoActual;
          turnosPend = _turnosPendientes;
        }
      }
      // 1.35 (UI-23): la línea de contexto se compone con
      // la misma carga (para el dueño también: su turno
      // local es null y manda la resolución del espejo).
      final lineaContexto = await _computarLineaContexto(turnoAct);
      // v1.3.3 (Argón): el entrenador ve SU cobrado (filtrado por él e
      // incluye su cola offline), no el global del gym (privacidad y
      // cuadre con MiTurnoScreen). El dueño sigue con el total global.
      // (fix medianoche, Argón): si hay un turno ABIERTO que cruzó la
      // medianoche, el cobrado se cuenta con fecha_turno para que lo que
      // ve en pantalla coincida con lo que va a cerrar.
      String? fechaCobro;
      if (turnoAct != null) {
        final estAbierto = '${turnoAct['estado']}';
        if (estAbierto == 'abierto_local' ||
            estAbierto == 'abierto_sincronizado') {
          fechaCobro = '${turnoAct['fecha_turno']}';
        }
      }
      final cobradoHoy = _auth.isOwner
          ? (cobrado['efectivo'] ?? 0) + (cobrado['transferencia'] ?? 0)
          : (await miTurnoHoy(_auth.telegramId, fecha: fechaCobro)).$1;
      // Aviso "llevas +Xh sin subir" (item 10: horas configurables)
      String? aviso;
      // 1.36 H-C1 (136-331): la referencia ya no exige un
      // push previo — sin push manda la op pendiente más
      // vieja (res[23]); los pendientes sin ninguna marca
      // legible siguen sin aviso de horas (no se inventa).
      final refAviso = referenciaAntiguedadPendientes(
          ultimaPush: det.ultimaPush as DateTime?,
          opMasVieja: res[23] as DateTime?);
      if (quiereAviso && porSubir > 0 && refAviso != null) {
        // H-05: diferencia entre instantes, en UTC (no el reloj
        // local crudo del teléfono).
        final horas = ahoraUtcReal().difference(refAviso).inHours;
        if (horas >= horasUmbral) {
          aviso = '⏳ Llevas $horas h sin subir cambios';
        }
      }
      if (mounted) {
        setState(() {
          _vencen = v.length;
          _atras = a.length + a30.length;
          _atras30 = a30.length;
          _pendiente = p;
          _porRecoger = porRecoger;
          _pendienteUsd = res[19] as double;
          if (_auth.isOwner) {
            _cobradoHoyEf = cobrado['efectivo'] ?? 0;
            _cobradoHoyTr = cobrado['transferencia'] ?? 0;
          }
          _cobradoHoy = cobradoHoy;
          _cumpleHoy = cumple.length;
          // 1.39 (Argón M1-03b): lectura fallida = se
          // conserva la última cifra buena y se marca la
          // fuente; jamás se asienta un 0 nacido de un error.
          if (incidAbiertas != null) {
            _incidenciasAbiertas = incidAbiertas;
            _incidenciasSinVerificar = false;
          } else {
            _incidenciasSinVerificar = true;
          }
          _avisosPendientes = res[15] as int;
          // 1.39 (Argón M1-03a): ídem con «pagaron el mes»
          // (res[16] Segura): null conserva y marca.
          final pagaronMesLeido = res[16] as int?;
          if (pagaronMesLeido != null) {
            _pagaronMes = pagaronMesLeido;
            _pagaronMesSinLeer = false;
          } else {
            _pagaronMesSinLeer = true;
          }
          _activosMes = res[20] as int;
          // res[21] era la serie de los últimos 7 días:
          // su gráfica salió de la principal por
          // decisión de Jc (1.38, 2026-11-20) y su
          // consulta murió con ella (ARGON-138 P1-B1):
          // el hueco del lote trae un valor vacío y su
          // resultado no se guarda ni se pinta.
          _tarifaMes = res[17] as int;
          // 1.39 (Hydrogen H-07, adjudicado): ídem con el
          // neto de nómina (res[18]): null conserva la
          // cifra anterior y MARCA la fuente sin leer —
          // antes era la única lectura que fallaba en
          // silencio, sin bandera alguna.
          final neto = res[18] as double?;
          if (neto != null) {
            _pagoEntrenadoresNeto = neto;
            _pagoEntrenadoresNetoSinLeer = false;
          } else {
            _pagoEntrenadoresNetoSinLeer = true;
          }
          _avisoSync = aviso;
          _nombreVisible = nombreVisible;
          _turnosSinReporte = turnosSinRep;
          _turnoActual = turnoAct;
          _turnosPendientes = turnosPend;
          _turnoSinLeer = turnoSinLeer;
          _lineaContexto = lineaContexto;
          // 1.39 (Argón M1-02): cada carga buena ordena a
          // la bandeja «Por Decidir» releer sus fuentes
          // (su refrescoTick): la bandeja ya no vive de la
          // foto del arranque.
          _tickPorDecidir++;
        });
        // v1.8.0 (bug de campo): la SyncPill se re-suscribe al
        // volver a Home y el stream del motor no tiene replay:
        // nacía en «Al día» hasta el próximo _emit. Re-emitir el
        // estado recomputado (sin await, con unawaited como el
        // resto de llamadas del sitio) para que la píldora nunca
        // nazca desfasada tras un refresco.
        unawaited(SyncEngine.instance.reemitirEstado());
        // v1.4.0: calentar la caché de nómina tras cargar el home
        // (asegurar() no hace nada si la huella sigue fresca; el
        // catchError blinda el Future no esperado ante cualquier
        // fallo de BD — auditoría del código, terra).
        unawaited(NominaPrecalc.instance
            .asegurar(hoyHabanaIso().substring(0, 7))
            .catchError((_) => 0));
      }
      // 1.28 (M3-A5): la reconciliación de turnos corre tras
      // pintar, en segundo plano (ver _reconciliarTurnosEnFondo).
      if (!_auth.isOwner) _reconciliarTurnosEnFondo(genTurnoCarga);
      // v1.8.0: señal de atención del dueño en segundo pase (las
      // RPC no bloquean el pintado local; ver _cargarAtencionDueno).
      if (_auth.isOwner) unawaited(_cargarAtencionDueno());
      // 1.29 (Oleada 5, FB-12): el buzón, también en
      // segundo pase y solo del dueño.
      if (_auth.isOwner) unawaited(_cargarBuzonDueno());
      // v1.19 (bandeja): visibilidad y badge en segundo pase (la
      // lectura del espejo no bloquea el pintado del home).
    } catch (e) {
      // Fix #29 (Sol): NO actualizar _lastFetch si falló.
      // M4 (Argón): loguear y retornar en vez de rethrow.
      AppLog.error('home', 'cargar_fallo', d: '$e');
      // Yunque 2.34 (B-3): el fallo se NOMBRA en pantalla
      // (banner de base no disponible), no solo en bitácora.
      if (mounted) setState(() => _falloCarga = true);
      return;
    } finally {
      _cargando = false;
      // La recarga forzada pendiente corre UNA vez, salga la
      // carga por éxito o por fallo; la bandera se limpia
      // antes de lanzar para que no haya recursión: solo un
      // evento forzado NUEVO durante esa recarga la rearma.
      if (_refreshForzadoPendiente) {
        _refreshForzadoPendiente = false;
        if (mounted) unawaited(_cargar(forceRefresh: true));
      }
    }
    // Fix #29: solo marcar caché si llegamos aquí (éxito).
    _lastFetch = ahoraUtcReal();
    // Yunque 2.34 (B-3): una carga buena retira el banner.
    if (_falloCarga && mounted) setState(() => _falloCarga = false);
  }


  /// v1.8.0: segundo pase de _cargar (SOLO dueño): trae el conteo
  /// de personas esperando — la MISMA fuente que el bloque
  /// «Necesita tu atención» del Panel del dueño
  /// (la bandeja plus_reportes_listar vía
  /// PlusReportesService.pendientes).
  /// Si la RPC falla (sin conexión), el conteo conserva el
  /// último valor bueno y la fuente queda marcada «sin
  /// verificar» (SL-3 G01-2: antes el fallo dejaba un 0
  /// silencioso); Home sigue offline-first. La generación
  /// descarta resultados de refrescos ya superados.
  Future<void> _cargarAtencionDueno() async {
    final gen = ++_atencionGen;
    // SL-3 (G01-2): un fallo conserva el último conteo bueno
    // y marca su «sin verificar»; jamás deja el contador en
    // un cero que parezca leído (antes el catch vacío apagaba
    // la señal en silencio y el dueño podía no enterarse
    // nunca).
    var reportes = _atencion.reportesPlus;
    var reportesSinVerificar = _atencion.reportesSinVerificar;
    try {
      reportes = (await PlusReportesService().pendientes()).length;
      reportesSinVerificar = false;
    } catch (_) {
      reportesSinVerificar = true;
    }
    if (!mounted || gen != _atencionGen) return;
    setState(() {
      _atencion = SenalAtencion(
        reportesPlus: reportes,
        reportesSinVerificar: reportesSinVerificar,
      );
    });
  }

  /// SL-3 (G01-2): el aviso «sin verificar» de la atención
  /// en el Mostrador — solo existe si alguna consulta del
  /// segundo pase falló (con todo leído no ocupa, regla de
  /// Jc). No afirma conteos: dice qué no se pudo consultar.
  Widget _bannerAtencionSinVerificar() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(
          AppEspacio.lg, AppEspacio.md, AppEspacio.lg, 0),
      child: Tarjeta(
        color: AppColores.alerta.withValues(alpha: 0.12),
        child: Row(
          children: [
            const Icon(Icons.cloud_off_rounded, color: AppColores.alerta),
            const SizedBox(width: AppEspacio.sm),
            Expanded(
              child: Text(
                'Atención sin verificar: no se pudieron consultar '
                '${_atencion.textoSinVerificar}. Puede haber '
                'personas esperando que esta pantalla no está '
                'viendo.',
                style: AppTexto.secundario,
              ),
            ),
            // 1.39 (Hydrogen H-11, adjudicado): el aviso
            // ofrece su propio reintento, como el banner
            // de base — antes informaba sin salida.
            TextButton(
              onPressed: () => _cargarAtencionDueno(),
              child: const Text('Reintentar'),
            ),
          ],
        ),
      ),
    );
  }

  /// 1.29 (Oleada 5, FB-12): segundo pase del buzón del
  /// dueño. Cuenta SOLO datos locales ya presentes (el
  /// espejo de reservas en 'solicitada', el espejo de
  /// solicitudes_adelanto en 'pendiente' — la misma
  /// lectura de su bandeja —, el espejo de
  /// solicitudes_relleno en 'pendiente' y, desde la
  /// 1.30, el conteo de conciliaciones por comprobar
  /// sobre el espejo de pagos): ninguna RPC,
  /// Home sigue offline-first. Fail-silent POR FUENTE
  /// con la regla de la bandeja: un fallo de lectura
  /// conserva el conteo anterior de ESA fuente, nunca
  /// lo pone a 0 (ocultaría pendientes reales).
  Future<void> _cargarBuzonDueno() async {
    final gen = ++_buzonGen;
    var reservas = _buzon.reservas;
    var adelantos = _buzon.adelantos;
    var rellenos = _buzon.rellenos;
    var conciliaciones = _buzon.conciliaciones;
    // Yunque R5-M1-6: «verificado» exige que al menos una
    // fuente de ESTE pase haya leído de verdad (o que un
    // pase anterior ya lo hubiera hecho): un arranque en
    // frío con las cuatro lecturas fallidas no puede
    // presentarse como «nada pendiente».
    var verificado = _buzon.verificado;
    // 1.39 (Hydrogen H-10, adjudicado): la verificación
    // es POR FUENTE, como en _cargarAtencionDueno — la
    // marca «leída» de cada fuente es pegajosa (su
    // primera lectura buena) y su «sin verificar» refleja
    // el último pase. Antes un solo `verificado` global
    // bastaba con 1 éxito de 4 para afirmar «al día»
    // sobre tres fuentes jamás leídas.
    var reservasLeida = _buzon.reservasLeida;
    var adelantosLeida = _buzon.adelantosLeida;
    var rellenosLeida = _buzon.rellenosLeida;
    var conciliacionesLeida = _buzon.conciliacionesLeida;
    var reservasSinVerificar = _buzon.reservasSinVerificar;
    var adelantosSinVerificar = _buzon.adelantosSinVerificar;
    var rellenosSinVerificar = _buzon.rellenosSinVerificar;
    var conciliacionesSinVerificar =
        _buzon.conciliacionesSinVerificar;
    try {
      final filas = await LocalDb.instance.allMirror('reservas');
      reservas =
          filas.where((r) => r['estado'] == 'solicitada').length;
      verificado = true;
      reservasLeida = true;
      reservasSinVerificar = false;
    } catch (_) {
      reservasSinVerificar = true;
    }
    try {
      final todas =
          await SolicitudesAdelantoService.instance.todasParaDueno();
      adelantos =
          todas.where((s) => s.estado == 'pendiente').length;
      verificado = true;
      adelantosLeida = true;
      adelantosSinVerificar = false;
    } catch (_) {
      adelantosSinVerificar = true;
    }
    try {
      rellenos = (await SolicitudesRellenoService.instance
              .pendientesParaDueno())
          .length;
      verificado = true;
      rellenosLeida = true;
      rellenosSinVerificar = false;
    } catch (_) {
      rellenosSinVerificar = true;
    }
    // 1.30 (Oleada D2, UI130-33): la cuarta fuente — las
    // transferencias por comprobar, con el MISMO conteo
    // espejo que alimenta la fila de urgencia del
    // Dashboard (ConciliacionService.conteoPorComprobar:
    // pendiente + problema según conciliacionAccionable,
    // con el overlay de marcas en cola, así que lo que el
    // dueño marca en su teléfono deja de contar al
    // instante). En su propio try y con la regla de la
    // casa: un fallo conserva el conteo anterior de ESTA
    // fuente, nunca lo pone a 0.
    try {
      conciliaciones =
          await ConciliacionService.instance.conteoPorComprobar();
      verificado = true;
      conciliacionesLeida = true;
      conciliacionesSinVerificar = false;
    } catch (_) {
      conciliacionesSinVerificar = true;
    }
    if (!mounted || gen != _buzonGen) return;
    setState(() {
      _buzon = ConteoBuzon(
          reservas: reservas,
          adelantos: adelantos,
          rellenos: rellenos,
          conciliaciones: conciliaciones,
          verificado: verificado,
          reservasLeida: reservasLeida,
          adelantosLeida: adelantosLeida,
          rellenosLeida: rellenosLeida,
          conciliacionesLeida: conciliacionesLeida,
          reservasSinVerificar: reservasSinVerificar,
          adelantosSinVerificar: adelantosSinVerificar,
          rellenosSinVerificar: rellenosSinVerificar,
          conciliacionesSinVerificar: conciliacionesSinVerificar);
    });
  }

  /// 1.39 (Hydrogen H-10, adjudicado): el aviso «sin
  /// verificar» del Buzón — gemelo del de la atención
  /// (SL-3): solo existe si alguna fuente del segundo
  /// pase falló en el último intento. No afirma conteos:
  /// dice qué no se pudo consultar, para que un «al día»
  /// jamás se apoye en una fuente jamás leída en
  /// silencio.
  Widget _bannerBuzonSinVerificar() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(
          AppEspacio.lg, AppEspacio.md, AppEspacio.lg, 0),
      child: Tarjeta(
        color: AppColores.alerta.withValues(alpha: 0.12),
        child: Row(
          children: [
            const Icon(Icons.cloud_off_rounded, color: AppColores.alerta),
            const SizedBox(width: AppEspacio.sm),
            Expanded(
              child: Text(
                'Buzón sin verificar: no se pudieron consultar '
                '${_buzon.textoSinVerificar}. Puede haber '
                'pendientes que esta pantalla no está viendo.',
                style: AppTexto.secundario,
              ),
            ),
            // 1.39 (Hydrogen H-11, adjudicado): su propio
            // reintento, como el banner de atención.
            TextButton(
              onPressed: () => _cargarBuzonDueno(),
              child: const Text('Reintentar'),
            ),
          ],
        ),
      ),
    );
  }

  /// El icono de cada parte del Buzón (la rejilla de la
  /// principal nueva): el mismo vocabulario de iconos
  /// que usan las filas de Por Decidir y las bandejas.
  IconData _iconoBuzon(DestinoBuzon destino) => switch (destino) {
        DestinoBuzon.reservas => Icons.shopping_bag_rounded,
        DestinoBuzon.adelantos => Icons.request_quote_rounded,
        DestinoBuzon.rellenos => Icons.science_rounded,
        DestinoBuzon.conciliaciones => Icons.fact_check_rounded,
      };

  /// La rejilla de las partes del Buzón (1.29 FB-12;
  /// 1.39: rejilla de 2 columnas, TODO visible sin
  /// deslizar — el carril horizontal quedó rechazado:
  /// ningún pendiente puede quedar fuera de pantalla;
  /// la portada anuncia [ConteoBuzon.partes] entero y
  /// el ítem impar se expande al 100 % del ancho, cero
  /// huecos R4. DECISIÓN DE JC 2026-11-22: adelantos y
  /// rellenos viven SOLO en el Buzón).
  ///
  /// E3-G (G-A, 2026-11-27): la rejilla sale de su
  /// antigua tarjeta propia y vive como la zona
  /// «Buzón» del bloque Acción fundido (ver
  /// _bloqueAccion), bajo su rótulo y dentro de la
  /// misma superficie con filete naranja. La rejilla
  /// en sí no cambia.
  Widget _rejillaBuzon() {
    final partes = _buzon.partes;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (var f = 0; f < partes.length; f += 2) ...[
          if (f > 0) const SizedBox(height: AppEspacio.sm),
          // IntrinsicHeight: sin él, el Row con
          // stretch dentro del ListView (alto sin
          // cota) revienta el layout de la tarjeta
          // (cazado en el banco del demo de esta misma
          // composición).
          IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(child: _celdaBuzon(partes[f])),
                if (f + 1 < partes.length) ...[
                  const SizedBox(width: AppEspacio.sm),
                  Expanded(child: _celdaBuzon(partes[f + 1])),
                ],
              ],
            ),
          ),
        ],
      ],
    );
  }

  /// Una celda de la rejilla del Buzón: icono + cifra
  /// protagonista + etiqueta corta, a su bandeja en un
  /// toque (el mismo destino de siempre, [_abrirBuzon]).
  Widget _celdaBuzon(ParteBuzon parte) {
    return Material(
      color: AppColores.superficieElevada(context),
      borderRadius: BorderRadius.circular(AppRadio.md),
      child: InkWell(
        borderRadius: BorderRadius.circular(AppRadio.md),
        onTap: () => _abrirBuzon(parte.destino),
        child: Padding(
          padding: const EdgeInsets.all(AppEspacio.sm),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(_iconoBuzon(parte.destino),
                      size: 18, color: AppColores.naranja),
                  const SizedBox(width: AppEspacio.xs),
                  Text('${parte.conteo}',
                      style: AppTexto.displayPequeno.copyWith(
                        fontWeight: FontWeight.w800,
                      )),
                ],
              ),
              const SizedBox(height: 2),
              Text(parte.etiqueta,
                  style: AppTexto.secundario, maxLines: 2),
            ],
          ),
        ),
      ),
    );
  }

  void _abrirBuzon(DestinoBuzon destino) {
    switch (destino) {
      case DestinoBuzon.reservas:
        _ir(const ReservasScreen());
      case DestinoBuzon.adelantos:
        _ir(const SolicitudesAdelantoScreen());
      case DestinoBuzon.rellenos:
        _ir(const ServiciosAdminScreen());
      // 1.30 (D2, UI130-33): la cuarta parte abre la
      // bandeja de Conciliación (la misma pantalla que
      // la fila de urgencia del Dashboard).
      case DestinoBuzon.conciliaciones:
        _ir(const ConciliacionScreen());
    }
  }

  Future<void> _salir() async {
    // 1.23 (auditoría extra #3): aviso previo a la purga. Si hay
    // comprobantes u ops/fotos de incidencias privadas SIN SUBIR,
    // la purga los destruye: el diálogo lo dice con los números
    // y el botón pasa a «Cerrar sesión igualmente». Sin
    // pendientes, el diálogo es el de siempre.
    final aviso = await avisoPerdidaAlCerrarSesion();
    if (!mounted) return;
    final ok = await showDialog<bool>(
      context: context,
      // 1.37 (HOME-D13): sobre DialogoApp, la pieza de
      // la casa (forma, título en rol y scroll con ancho
      // máximo), no AlertDialog crudo.
      builder: (ctx) => DialogoApp(
        titulo: 'Cerrar sesión',
        contenido: Text(aviso ??
            'Tus operaciones pendientes se quedan guardadas en el teléfono.'),
        acciones: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancelar')),
          BotonPrimario(
            texto: aviso == null ? 'Salir' : 'Cerrar sesión igualmente',
            onPressed: () => Navigator.pop(ctx, true),
            expandido: false,
          ),
        ],
      ),
    );
    if (ok != true) return;
    // v1.2.5: purga de datos sensibles antes de cerrar sesión.
    // 1.39 (corr139-g6 nº38): si la purga o el cierre lanzan,
    // el fallo se DICE y la pantalla queda viva para
    // reintentar — antes la excepción moría en silencio y el
    // usuario creía haber salido (o no) sin saberlo.
    try {
      await LocalDb.purgaAlCerrarSesion();
      await _auth.signOut();
    } catch (e) {
      if (!mounted) return;
      mostrarSnack(context,
          'No se pudo cerrar la sesión. Revisa la conexión '
          'e inténtalo de nuevo.',
          significado: SignificadoChip.error);
      return;
    }
    // v1.4.4: sin navegación manual: la raíz (RaizSesion) detecta
    // la sesión cerrada y muestra Login. El pushReplacement
    // anterior reemplazaba la ruta raíz y la dejaba sin reaccionar
    // a cierres posteriores.
  }

  void _ir(Widget w) {
    Navigator.of(context)
        .push(RutaIron(builder: (_) => w))
        // Gemini: forzar refresh al volver (bypass caché 30s).
        .then((_) {
      if (mounted) _cargar(forceRefresh: true);
    });
  }

  /// v1.12.0 (F4): avisos del dueño en PopUp al montar Home (solo
  /// entrenadores; el dueño gestiona sus avisos en Administración).
  /// En modo 'una_vez' se marca visto AL MONTARSE el PopUp (en
  /// SQLite, antes de mostrar: si el proceso muere con el diálogo
  /// abierto, el aviso NO vuelve). En modo 'descartable' se marca
  /// al cerrarse el diálogo (cualquier forma de cierre). El sync
  /// jamás dispara el PopUp: solo esta pantalla observa la lista.
  Future<void> _mostrarAvisosDueno() async {
    if (AuthService().isOwner) return;
    List<AvisoEntrenador> avisos;
    try {
      avisos = await AvisosEntrenadorService.instance.vigentesSinVer();
    } catch (_) {
      return;
    }
    if (!mounted || avisos.isEmpty) return;
    for (final aviso in avisos) {
      if (!mounted) return;
      if (aviso.modo == 'una_vez') {
        try {
          await AvisosEntrenadorService.instance.marcarVisto(aviso);
        } catch (_) {}
      }
      // 1.39 (Argón M1-08): tras el await de marcarVisto el
      // State pudo desmontarse: sin esta re-comprobación el
      // showDialog caía sobre un context muerto.
      if (!mounted) return;
      await showDialog<void>(
        context: context,
        // 1.37 (HOME-D13): sobre DialogoApp.
        builder: (ctx) => DialogoApp(
          titulo: aviso.titulo,
          contenido: Text(aviso.mensaje),
          acciones: [
            FilledButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: const Text('Entendido'),
            ),
          ],
        ),
      );
      if (aviso.modo == 'descartable') {
        try {
          await AvisosEntrenadorService.instance
              .marcarVisto(aviso, descartado: true);
        } catch (_) {}
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final esDueno = _auth.isOwner;
    final cascara = Scaffold(
      // 1.35 (UX-09): el marco vive sobre el fondo con
      // profundidad (resplandor de marca en oscuro; el
      // contenido de los pilares no pinta fondo propio
      // y lo deja ver).
      body: Stack(
        fit: StackFit.expand,
        children: [
          const FondoProfundidad(),
          SafeArea(
            child: Column(
          children: [
            CabeceraMarco(
              rol: _rolSimple(),
              nombre: _nombreVisible ?? _auth.displayName,
              onSyncTap: () => _ir(const ColaScreen()),
              onLupa: () => _ir(const LupaUniversalScreen()),
              onAccionPerfil: _accionPerfilMarco,
              // 1.35 (UI-22): plegado por scroll.
              plegada: _cabeceraPlegada,
              // SL-X2 (G01-10): sombra según scroll.
              conScroll: _cabeceraConScroll,
              // 1.35 (CAMPO-16): la actividad reciente
              // junto a la lupa, como pidió Jc — el mismo
              // destino de siempre por la vía _ir. (Al
              // final de la llamada a propósito: la
              // ventana de lectura del test de G01-10
              // queda como en la base.)
              onActividad: () => _ir(const ActividadScreen()),
            ),
            // 1.39 (G-G-02): con sesión del banco, la
            // franja de cuenta de prueba va fija sobre
            // el contenido, en cualquier pilar y rol.
            if (_auth.esSesionBanco) const FranjaCuentaPrueba(),
            // VER-5: la banda del aviso de versión, fija
            // sobre el pilar principal mientras el
            // veredicto pida aviso (sin veredicto, ni un
            // píxel — cero espacios muertos).
            if (_pilarActivo == 0 &&
                _veredictoVersion != null &&
                _veredictoVersion!.requiereAviso)
              _bandaVersionGestion(),
            Expanded(
              // 1.35 (UI-22): el sensor de desplazamiento
              // de los pilares (las notificaciones suben
              // desde cualquier lista vertical del pilar).
              child: NotificationListener<ScrollNotification>(
                onNotification: _alDesplazar,
                child: FundidoAlCambiar(
                indice: _pilarActivo,
                child: IndexedStack(
                index: _pilarActivo,
                children: [
                  for (var i = 0; i < 4; i++)
                    if (_pilaresVisitados.contains(i))
                      KeyedSubtree(
                        key: ValueKey('pilar-$i'),
                        // 1.34 Campo 2 (P-8): cada pilar en su
                        // propia capa de raster — un repintado
                        // dentro de un pilar (su lista al
                        // desplazar) no invalida la pintura de
                        // los demás ni de la cáscara de Home.
                        child: RepaintBoundary(
                          child: _pilarParaMostrar(i, esDueno),
                        ),
                      )
                    else
                      SizedBox.shrink(key: ValueKey('pilar-vacio-$i')),
                ],
                ),
                ),
              ),
            ),
            ],
            ),
          ),
          // 1.39 (Argón H-04): el velo del arranque en
          // frío — la misma cara de marca que abre la app
          // (MarcaArranque), pero opaca y ABSORBENTE:
          // hasta que la revisión de bloqueo termina, la
          // principal ni se ve ni se toca. Si toca PIN,
          // su pantalla se monta ENCIMA de este velo (la
          // revisión la espera dentro de la secuencia).
          if (_veloArranque)
            Positioned.fill(
              child: AbsorbPointer(
                key: const ValueKey('velo-arranque'),
                child: const MarcaArranque(),
              ),
            ),
        ],
      ),
      // 1.39 (Argón H-04): sin Dock bajo el velo del
      // arranque — sería principal usable antes del PIN.
      bottomNavigationBar: _veloArranque
          ? null
          : BarraPilares(
              key: const ValueKey('marco-pilares'),
              activo: _pilarActivo,
              esDueno: esDueno,
              urgencias: urgenciasHome(
                atras: _atras,
                incidencias: _incidenciasAbiertas,
                atencion: _atencion.total,
              ),
              onTap: _seleccionarPilar,
            ),
    );
    // 1.40 (E1-G-1): el atrás del sistema ya no cierra la
    // app desde un pilar. La cáscara es UNA ruta raíz y los
    // pilares no son rutas (IndexedStack): sin esto, el
    // atrás caía sobre la ruta raíz y Android salía. Con
    // cualquier pilar que no sea el Mostrador activo, el
    // atrás vuelve al Mostrador (patrón Android estándar);
    // solo desde el Mostrador el atrás sale. Las pantallas
    // empujadas con _ir son rutas propias y se cierran
    // antes, sin pasar por aquí; los PopScope de los
    // editores viven en sus rutas y no se tocan.
    // Decisión del carril: el atrás NO colapsa antes el
    // estado interno del pilar (búsqueda/segmento) — el
    // IndexedStack lo conserva montado, así que volver al
    // pilar encuentra todo como estaba; colapsarlo sería
    // destruir contexto sin ganar nada.
    return PopScope(
      canPop: _pilarActivo == 0,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _seleccionarPilar(0);
      },
      child: cascara,
    );
  }

  Widget _cuerpoPilar(int i, bool esDueno) {
    switch (i) {
      case 1:
        return PilarClientes(esDueno: esDueno);
      case 2:
        return const PilarTienda();
      case 3:
        return PilarNegocio(esDueno: esDueno);
      default:
        return _cuerpoMostrador(esDueno);
    }
  }

  /// El Pilar 1: el scroll de Hoy de siempre (banner de
  /// sync honesto + diagnóstico del espejo + secciones por
  /// rol, con su cascada de entrada) y el Dock de acciones
  /// pegado al pie. El scroll lo recuerda PageStorageKey.
  /// ARGON-RESTO-B (B6): la lectura de los datos de la
  /// puerta, extraída de la carga de la principal. La
  /// comparten tres momentos: la carga, la APERTURA de
  /// la puerta y el regreso al pilar principal — antes
  /// solo se leían al cargar, y tras editar las tarjetas
  /// en el Pilar Negocio la puerta enseñaba el número
  /// viejo hasta reabrir la app. Lectura defensiva: si
  /// falla, se conservan los valores anteriores y la
  /// principal carga igual.
  Future<void> _leerDatosTransferencia() async {
    try {
      final ajPuerta = await LocalDb.instance.getAjustes();
      _datosTransferencia = <String, String>{
        'bandec': '${ajPuerta['tarjeta_bandec'] ?? ''}'.trim(),
        'bpa': '${ajPuerta['tarjeta_bpa'] ?? ''}'.trim(),
        'movil': '${ajPuerta['movil_confirmacion'] ?? ''}'.trim(),
        'titular': '${ajPuerta['titular'] ?? ''}'.trim(),
      };
      _montoTransferenciaTxt = fmtMonto(
          montoAjusteTolerante(ajPuerta['transferencia']) ?? 2500);
    } catch (e) {
      AppLog.error('home', 'cargar_datos_transferencia_fallo',
          d: '$e');
    }
  }

  /// VER-5: reevalúa el veredicto suave de versión con
  /// los ajustes locales y la instalada. Defensivo como
  /// la lectura de la puerta: un fallo conserva el
  /// veredicto anterior y no tumba nada. Si el veredicto
  /// cambió, repinta (la banda vive sobre el pilar
  /// principal); si pide aviso y ya hubo una sync en la
  /// sesión, la ventana de una-vez-por-objetivo se
  /// intenta (ella misma decide por su marca).
  Future<void> _evaluarVersionGestion() async {
    try {
      final ajustes = await LocalDb.instance.getAjustes();
      final instalada = VersionApp.enCache ?? await VersionApp.leer();
      final v = veredictoVersionGestion(
        instaladaCruda: instalada,
        ajustes: ajustes,
        hoyHabana: ahoraHabana(),
        ahoraReal: DateTime.now().toUtc(),
      );
      final cambio = v?.estado != _veredictoVersion?.estado ||
          v?.versionObjetivo != _veredictoVersion?.versionObjetivo ||
          v?.instalada != _veredictoVersion?.instalada;
      _veredictoVersion = v;
      if (cambio && mounted) setState(() {});
      if (v != null && v.requiereAviso && _syncOcurrioSesion) {
        unawaited(_quizasMostrarVentanaVersion(v));
      }
    } catch (e) {
      AppLog.error('home', 'evaluar_version_gestion_fallo', d: '$e');
    }
  }

  /// VER-5: la ventana del aviso — una vez por versión
  /// objetivo en este teléfono (marca en PerfilService).
  /// La marca se escribe ANTES de enseñar: si el proceso
  /// muere con la ventana abierta, no se repite; la
  /// banda queda de recordatorio.
  Future<void> _quizasMostrarVentanaVersion(
      VeredictoVersionGestion v) async {
    if (_ventanaVersionEnCurso || !mounted) return;
    final objetivo = v.versionObjetivo;
    if (objetivo == null) return;
    _ventanaVersionEnCurso = true;
    try {
      final perfil = PerfilService.instance;
      if (await perfil.getVentanaVersionGestion() == objetivo) return;
      await perfil.setVentanaVersionGestion(objetivo);
      await WidgetsBinding.instance.endOfFrame;
      if (!mounted) return;
      // Sobre DialogoApp, como todos los diálogos de
      // esta pantalla (contrato D13 de la casa).
      await showDialog<void>(
        context: context,
        builder: (ctx) => DialogoApp(
          titulo: tituloVentanaVersionGestion(v),
          iconoTitulo: Icons.system_update_rounded,
          contenido: Text(cuerpoVentanaVersionGestion(v)),
          acciones: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: const Text('Luego'),
            ),
            TextButton(
              onPressed: () {
                Navigator.of(ctx).pop();
                unawaited(launchUrl(
                  uriWhatsAppVersionGestion(v),
                  mode: LaunchMode.externalApplication,
                ).catchError((_) => false));
              },
              child: const Text('Pedir la actualización'),
            ),
          ],
        ),
      );
    } catch (_) {
      // El aviso jamás rompe la principal: la banda sigue.
    } finally {
      _ventanaVersionEnCurso = false;
    }
  }

  /// VER-5: la banda del aviso sobre el pilar principal
  /// (franja fija bajo la cabecera, como la de cuenta de
  /// prueba). Solo existe si el veredicto pide aviso:
  /// sin veredicto no ocupa ni un píxel.
  Widget _bandaVersionGestion() {
    final v = _veredictoVersion!;
    final color = v.esMinima ? AppColores.error : AppColores.naranja;
    return Container(
      width: double.infinity,
      color: AppColores.superficie(context),
      padding: const EdgeInsets.symmetric(
          horizontal: AppEspacio.md, vertical: AppEspacio.sm),
      child: Row(
        children: [
          Icon(Icons.system_update_rounded, size: 18, color: color),
          const SizedBox(width: AppEspacio.sm),
          Expanded(
            child: Text(
              textoBandaVersionGestion(v),
              style: AppTexto.cuerpo.copyWith(
                  fontWeight: FontWeight.w600,
                  color: AppColores.texto(context)),
            ),
          ),
          TextButton(
            onPressed: () => unawaited(launchUrl(
              uriWhatsAppVersionGestion(v),
              mode: LaunchMode.externalApplication,
            ).catchError((_) => false)),
            child: const Text('Pedir'),
          ),
        ],
      ),
    );
  }

  /// 1.38 (CAMPO-G16): el diálogo de la puerta «Datos
  /// para transferir»: la tarjeta de solo lectura que ya
  /// existe (la misma del cobro por transferencia), con
  /// los datos de los ajustes locales. Sin cliente en
  /// contexto: copiar funciona igual, y la tarjeta va
  /// SIN botones de envío (no hay destinatario:
  /// ARGON-RESTO-B B3) — enviar con destinatario y
  /// monto vive en el flujo de cobro, como hasta ahora.
  /// El contenido es una Column SIN desplazable propio:
  /// DialogoApp aporta el único (la lección de
  /// CAMPO-G15).
  Future<void> _mostrarDatosTransferir() async {
    // B6: lectura fresca al abrir, no la de la carga.
    await _leerDatosTransferencia();
    if (!mounted) return;
    showDialog<void>(
      context: context,
      builder: (ctx) => DialogoApp(
        titulo: 'Datos para transferir',
        iconoTitulo: Icons.account_balance_rounded,
        contenido: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TarjetaDatosTransferir(
              bandec: _datosTransferencia['bandec'] ?? '',
              bpa: _datosTransferencia['bpa'] ?? '',
              movil: _datosTransferencia['movil'] ?? '',
              titular: _datosTransferencia['titular'] ?? '',
              telefonoClienteWa: '',
              montoTxt: _montoTransferenciaTxt,
              sinCliente: true,
            ),
            const SizedBox(height: AppEspacio.md),
            const Text(
              'Solo lectura. Para cambiarlos: '
              'Administración → Datos bancarios '
              '(solo el dueño).',
              style: AppTexto.secundario,
            ),
          ],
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

  Widget _cuerpoMostrador(bool esDueno) {
    final items = <Widget>[
      // Yunque 2.34 (B-3): si la base no abrió, eso va
      // PRIMERO — por encima del banner de sync y de los
      // contadores en cero, que sin este aviso mienten.
      if (_falloCarga)
        KeyedSubtree(
            key: const ValueKey('home-fallo-base'),
            child: _bannerFalloBase()),
      KeyedSubtree(
          key: const ValueKey('home-banner'), child: _bannerSync()),
      // SL-3 (G01-2): la atención del dueño sin verificar se
      // nombra aquí — no se apaga en un cero silencioso.
      if (_atencion.sinVerificar)
        KeyedSubtree(
            key: const ValueKey('home-atencion-sin-verificar'),
            child: _bannerAtencionSinVerificar()),
      // 1.39 (Hydrogen H-10, adjudicado): el Buzón sin
      // verificar también se nombra — una fuente que
      // falló en el último pase no se apaga en silencio.
      if (_buzon.sinVerificar)
        KeyedSubtree(
            key: const ValueKey('home-buzon-sin-verificar'),
            child: _bannerBuzonSinVerificar()),
      const TarjetaDiagnosticoEspejo(key: ValueKey('home-diagnostico')),
      // 1.35 (UI-23): la línea de contexto abre el
      // contenido, sobre el Pulso: día, fecha y turno en
      // texto secundario, sin tarjeta propia.
      // SL-3 (G01-1): la entrada al editor de la estación
      // diaria, permanente y discreta (un solo icono).
      // Antes «Personalizar mi día» solo existía dentro
      // del bloque de vacío de las vistas de Hoy: con
      // bloques presentes no se podía personalizar.
      // F02-PB (z06_mostrador-3): es el ÚNICO acceso
      // también en estado vacío (los TextButton de las
      // vistas vacías se retiraron).
      // Campo 1.35 (2026-11-17): el icono vive EN la
      // línea de contexto, a su derecha — ocupaba una
      // fila propia de 48 dp a todo ancho para un icono
      // de 20, y entre esa fila y la línea la cabecera
      // del Mostrador reservaba una banda casi vacía
      // sobre la primera tarjeta (Jc en campo: «qué feo
      // se ve eso y seguimos con esos huecos vacíos»).
      // 1.38 (G8 · mejora sobre el diseño restaurado):
      // la franja de contexto va COMPACTA — su alto lo
      // manda el texto, no el botón: el IconButton de
      // personalizar lleva diana reducida (36 dp) y la
      // banda respira sm en vez de md. En la 1.37.1 la
      // fila heredaba los 48 dp del IconButton por
      // defecto y la fecha/turno quedaba flotando en
      // una franja con huecos (Jc en campo, 2026-11-20:
      // «seguimos con secciones pésimamente diseñadas»).
      KeyedSubtree(
        key: const ValueKey('home-personalizar'),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(
              AppEspacio.lg, AppEspacio.sm, AppEspacio.lg, 0),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              if (_lineaContexto.isNotEmpty)
                Expanded(
                  child: KeyedSubtree(
                    key: const ValueKey('home-linea-contexto'),
                    child: Text(_lineaContexto,
                        style: AppTexto.secundario),
                  ),
                )
              else
                const Spacer(),
              // Campo 1.35 (2026-11-17): la frescura
              // cierra la línea en su forma corta («act.
              // 14:43») — dicha UNA sola vez en toda la
              // pantalla (composición aprobada por Jc);
              // fuera de la tarjeta del dinero, donde
              // antes se repetía al pie.
              // Reconciliación 1.36 (marco 200 %): la frescura
              // también cede espacio — a escala extrema de
              // letra, ella y el botón solos desbordaban la
              // fila por 32 px; con Flexible + elipsis la fila
              // aguanta sin cambiar la composición aprobada a
              // escala normal.
              Flexible(
                child: Padding(
                  padding: const EdgeInsets.only(left: AppEspacio.sm),
                  child: Text(_textoActCorto(),
                      key: const ValueKey('home-act'),
                      softWrap: false,
                      overflow: TextOverflow.ellipsis,
                      style: AppTexto.metadato),
                ),
              ),
              IconButton(
                key: const ValueKey('mostrador-personalizar'),
                tooltip: 'Personalizar mi día',
                // 1.38 (G8): diana compacta — la fila
                // mide lo que mide su texto.
                // ARGON-138 P1-B3: sin shrinkWrap, el
                // tapTargetSize del tema (Material 3,
                // padded) impone 48 dp de mínimo y anula
                // las constraints de 36: la fila volvía a
                // medir 48. Con shrinkWrap manda la
                // diana declarada. (En este SDK el ajuste
                // va por IconButton.styleFrom: el
                // constructor no trae el parámetro.)
                style: IconButton.styleFrom(
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                padding: const EdgeInsets.all(AppEspacio.sm),
                constraints: const BoxConstraints(
                    minWidth: 36, minHeight: 36),
                icon: const Icon(Icons.tune_rounded, size: 20),
                onPressed: _personalizarEstacion,
              ),
            ],
          ),
        ),
      ),
      // DES-PR-06 (aprobada por Jc 2026-11-21): la
      // puerta a «Todas las secciones» sube a un sitio
      // fijo y corto — una fila fina bajo la línea de
      // contexto, junto a «Personalizar mi día» — sin
      // tener que bajar todo el Mostrador para consultar
      // algo sin pendientes (p. ej. Cumpleaños). La
      // tarjeta del final se conserva.
      if (esDueno && !(_cargando && _lastFetch == null))
        KeyedSubtree(
          key: const ValueKey('home-todas-secciones-fija'),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(
                AppEspacio.lg, AppEspacio.xs, AppEspacio.lg, 0),
            child: PuertaTodasSeccionesFina(
                onTap: () => _ir(const IndiceSeccionesScreen())),
          ),
        ),
      ..._seccionesMostrador(esDueno),
      // 1.39 (principal nueva): la puerta «Datos para
      // transferir» (CAMPO-G16, para TODOS los roles)
      // ya no vive suelta al final del Mostrador: es la
      // celda derecha del Par Operativo, dentro de las
      // secciones de cada rol (ver _parOperativo) —
      // siempre visible junto a «Turnos de hoy», sin
      // bajar hasta el fondo. Su key
      // 'home-datos-transferir' se conserva en la celda.
      // 1.38 (alcance de secciones): la puerta
      // permanente al índice completo «Todas las
      // secciones», al final del Mostrador del dueño.
      // Es la única puerta de CONSULTA de la principal
      // que no depende de un conteo pendiente: las
      // zonas de arriba existen solo si hay algo que
      // atender, y el catálogo consultable vivía tras
      // el «Panel clásico» o tecleando en la Lupa (Jc
      // en campo, 2026-11-20: sin forma de consultar
      // ni los cumpleaños). Solo dueño, como el Panel
      // del que sale el catálogo; en la primera carga
      // (esqueleto) no se monta, como el resto de
      // secciones.
      if (esDueno && !(_cargando && _lastFetch == null))
        KeyedSubtree(
          key: const ValueKey('home-todas-secciones'),
          child: Padding(
            // ARGON-138 P1-B2: el espaciado estaba
            // invertido — encima de la tarjeta se
            // sumaban el aire de 24 de las secciones y
            // el md propio (36 dp de hueco) y debajo no
            // había nada: la tarjeta quedaba pegada al
            // Dock. Encima manda el aire de las
            // secciones (24, como en el resto del pie);
            // debajo, el respiro lg de la casa.
            padding: const EdgeInsets.fromLTRB(
                AppEspacio.lg, 0, AppEspacio.lg, AppEspacio.lg),
            child: PuertaTodasSecciones(
                onTap: () => _ir(const IndiceSeccionesScreen())),
          ),
        ),
    ];
    return Column(
      children: [
        Expanded(
          child: RefrescoIron(
            // 1.34 Campo 2 (P-7): regla de Jc — fresco
            // (≤10 min) solo relee; viejo corre un ciclo
            // completo antes (refrescoGeneralIron).
            onRefresh: () => refrescoGeneralIron(
                releer: () => _cargar(forceRefresh: true)),
            child: EntradaCascada(
              child: ListView.builder(
              key: const PageStorageKey<String>('mostrador-scroll'),
              controller: _scrollCtrl,
              physics: const AlwaysScrollableScrollPhysics(),
              itemCount: items.length,
              itemBuilder: (context, index) => items[index],
              ),
            ),
          ),
        ),
        // 1.35 (M-7): el Dock se recoge al bajar y
        // reaparece al subir o al volver arriba.
        AnimatedSize(
          // 1.35 (UI-13, corrección de la reconciliación):
          // duración por el token de la casa.
          duration: AppMovimiento.media,
          curve: Curves.easeOutCubic,
          alignment: Alignment.bottomCenter,
          child: !_dockVisible
              ? const SizedBox.shrink()
              : DockMostrador(
          esDueno: esDueno,
          onCobrar: () => _ir(const PagoScreen()),
          onServicio: () async {
            if (await permisoOperativoOkConRefresco(
                context,
                () => PermisosEntrenador().canVenderSuplementos,
                'vender servicios')) {
              // 1.33 (decisión de Jc): el Dock es de
              // ACCIONES — «Servicio» abre DIRECTO la
              // pantalla de vender (Servicios nace en su
              // zona Vender), como Cobrar abre el cobro y
              // Pase el pase diario. Antes solo saltaba al
              // Pilar Tienda: mismo icono y mismo destino
              // que la pestaña Tienda (redundancia cazada
              // por Jc en campo). El hub completo (Día ·
              // Inventario · Análisis · Suplementos) sigue
              // viviendo en la pestaña, intacto.
              _ir(const ServiciosScreen());
            }
          },
          onPase: () => _ir(const PagoDiarioScreen()),
          onInscribir: () async {
            if (await permisoOperativoOkConRefresco(
                context,
                () => PermisosEntrenador().canInscribirClientes,
                'inscribir clientes')) {
              _ir(const InscribirScreen());
            }
          },
          onSuplemento:
              esDueno ? () => _ir(const SuplementosScreen()) : null,
          onGasto: esDueno ? () => _ir(const GastosScreen()) : null,
        ),
        ),
      ],
    );
  }

  /// Menú de perfil de la cabecera del marco: cada acción
  /// cae en la pantalla de siempre.
  void _accionPerfilMarco(String accion) {
    switch (accion) {
      case 'perfil':
      case 'respaldo':
        _ir(const AjustesScreen());
      case 'auditoria':
        _ir(const AuditoriaScreen());
      case 'diagnostico':
        _ir(const SaludSyncScreen());
      case 'ayuda':
        _ir(const AyudaScreen());
      case 'tema':
        unawaited(ThemeController.ciclo());
      case 'salir':
        unawaited(_salir());
    }
  }

  /// Compuerta 5 del veredicto g132: si Android mató la app
  /// con el selector de fotos abierto, al rehidratar la
  /// cáscara OFRECE la foto recuperada en su contexto (la
  /// ficha del cliente o la inscripción en curso). Nunca se
  /// aplica en silencio; al resolver, el contexto se limpia
  /// para no ofrecerla en bucle.
  Future<void> _ofrecerFotoRecuperada() async {
    try {
      final rec = await consultarFotoRecuperadaAlRehidratar();
      if (rec == null || !mounted) return;
      final ctxFoto = rec.contexto;
      final acepta = await showDialog<bool>(
        context: context,
        // 1.37 (HOME-D13): sobre DialogoApp.
        builder: (ctx) => DialogoApp(
          titulo: 'Foto recuperada',
          contenido: const Text(
              'El selector de fotos se cerró sin entregar la '
              'imagen la última vez. ¿Quieres usar la foto que '
              'elegiste?'),
          acciones: [
            TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('Descartar')),
            BotonPrimario(
              texto: 'Usar la foto',
              expandido: false,
              onPressed: () => Navigator.pop(ctx, true),
            ),
          ],
        ),
      );
      if (!mounted) return;
      if (acepta != true) {
        await limpiarContextoFoto();
        return;
      }
      if (ctxFoto?.flujo == 'ficha_cliente') {
        final id = int.tryParse(ctxFoto?.entidadId ?? '');
        if (id == null) {
          await limpiarContextoFoto();
          return;
        }
        // G#26 (Hy4): el contexto se limpia DESPUÉS de
        // encolar, no antes — si encolarFoto lanzaba (el
        // archivo recuperado falta o está corrupto), el
        // contexto ya estaba borrado: la foto no se volvía
        // a ofrecer nunca y nadie avisaba. Ahora el fallo
        // se ve y el contexto queda para reintentarlo (o
        // descartarlo) en el próximo arranque.
        try {
          await FotosColaService.instance.encolarFoto(
            opUuid: const Uuid().v4(),
            clienteId: id,
            rutaOriginal: rec.archivo.path,
          );
        } catch (e) {
          AppLog.error('home', 'foto_recuperada_encolar_fallo',
              d: '$e');
          if (!mounted) return;
          // 1.37 (HOME-C3): aviso por el helper de la casa,
          // no SnackBar crudo.
          mostrarSnack(context,
              'No se pudo recuperar la foto elegida. Se volverá a ofrecer al abrir la app; también puedes elegirla de nuevo desde la ficha.');
          return;
        }
        await limpiarContextoFoto();
        LocalDb.limpiarFotoEliminadaSesion(id);
        if (!mounted) return;
        mostrarSnack(
            context, 'Foto recuperada aplicada (se sincronizará).');
        unawaited(SyncEngine.instance.push());
      } else if (ctxFoto?.flujo == 'inscribir') {
        await limpiarContextoFoto();
        if (!mounted) return;
        _ir(InscribirScreen(fotoInicial: File(rec.archivo.path)));
      } else {
        await limpiarContextoFoto();
      }
    } catch (_) {
      // La rehidratación jamás tumba la cáscara.
    }
  }


  Future<void> _cargarEstacion() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (!mounted) return;
      setState(() => _bloquesHoy = bloquesVisiblesEstacion(
          prefs.getStringList(kEstacionDiariaKey)));
    } catch (_) {
      // Sin preferencias, la estación enseña todo.
    }
  }

  Future<void> _personalizarEstacion() async {
    final elegidos = await showDialog<Set<String>>(
      context: context,
      builder: (_) => _DialogoEstacionDiaria(visibles: _bloquesHoy),
    );
    if (elegidos == null || !mounted) return;
    setState(() => _bloquesHoy = elegidos);
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList(
          kEstacionDiariaKey, elegidos.toList());
    } catch (_) {}
  }

  /// 1.32: las secciones del Mostrador (antes «Nivel 1
  /// Hoy»): la vista se parte por rol y cada vista recibe
  /// SOLO las secciones que pinta, ya construidas. 1.33:
  /// la barra «Buscar cliente» SALE de Hoy (decisión de
  /// Jc: era un resto de la Home anterior a los pilares y
  /// el tercer camino a lo mismo — la búsqueda vive en el
  /// buscador del Pilar Clientes y en la lupa universal de
  /// la cabecera, que no se tocan). El Mostrador abre
  /// directo en las Estadísticas Rápidas del dueño (orden
  /// de Jc en la 1.33; en la 1.32 la bandeja «Por Decidir»
  /// iba sobre el Pulso por la Compuerta 1) y justo
  /// debajo va «Por Decidir» con su conteo visible.
  List<Widget> _seccionesMostrador(bool esDueno) {
    // 1.36 H-B1 (136-333): en la PRIMERA carga (aún sin
    // ninguna foto buena) el Mostrador pinta el esqueleto
    // del tablero, no los contadores en cero.
    if (_cargando && _lastFetch == null) {
      return const [
        KeyedSubtree(
          key: ValueKey('home-cargando-esqueleto'),
          child: Padding(
            padding: EdgeInsets.fromLTRB(
                AppEspacio.lg, AppEspacio.md, AppEspacio.lg, 0),
            // (cierre de Aplica-136): variante en columna — la
            // de viewport explota como sección (alto ilimitado).
            child: SkeletonDashboard.seccion(),
          ),
        ),
      ];
    }
    if (esDueno) {
      return _VistaHoyDueno(
        bloquesHoy: _bloquesHoy,
        // Yunque 1.36 (C4-02): en doble cero la Zona 1
        // pasa a null, como la del entrenador desde
        // 136-1082: la sección no existe, sin hueco.
        finanzas: _zonaDineroVacia ? null : _zonaDinero(),
        // E3-G (G-A): el bloque Acción fundido (bandeja
        // + Buzón en una superficie) abre la pantalla.
        // La zona del Buzón dentro del bloque existe con
        // que UNA de sus cuatro partes traiga algo y el
        // conteo esté VERIFICADO (guarda H-C2 de la
        // 1.39: alguna fuente leída de verdad) — esa
        // decisión vive en _bloqueAccion.
        accion: _bloqueAccion(),
        // 1.39 (Argón M1-08): el bloque solo reserva su
        // aire superior cuando de verdad pinta algo (la
        // bandeja con contenido, el Buzón, el día en
        // cero, las alertas o el aviso de turnos): en un
        // día limpio sin nada que atender, el slot no
        // deja los 12 dp muertos que dejaba el Padding
        // incondicional.
        accionVisible: _hayAlgoEnBloqueAccion,
        // 1.39: el Par Operativo (Turnos de hoy | Datos
        // para transferir), siempre visible.
        parOperativo: _parOperativo(),
        // DES-PR-05 (aprobada por Jc 2026-11-21): la Zona
        // 3 no se construye con ambas celdas en cero (la
        // misma gramática de cero de la Zona 1 y de la
        // tarjeta del entrenador): un día con cobro pero
        // mes en cero no enseña una tarjeta de ceros.
        // 1.39 (Argón M1-03a): si el conteo del mes no se
        // pudo LEER, la zona no se esconde por el fallo:
        // se construye y dice que no se pudo leer.
        informe: _pagaronMes == 0 &&
                _pagoEntrenadoresNeto <= 0 &&
                !_pagaronMesSinLeer &&
                !_pagoEntrenadoresNetoSinLeer
            ? null
            : _zonaPulso(),
        onPersonalizar: _personalizarEstacion,
        // 1.39 (H-04): la foto de la bandeja para que el
        // texto de vacío no afirme una visibilidad falsa.
        porDecidirTiene: _bandejaTiene,
      ).secciones();
    }
    return _VistaHoyEntrenador(
      bloquesHoy: _bloquesHoy,
      // 1.36 (136-1082): en cero y sin nada que atender,
      // la tarjeta del entrenador no se construye.
      // 1.37 (HOME-D12): en su lugar la vista pinta el
      // estado cero honesto con «Turnos de hoy».
      finanzas: _miTurnoEnCero ? null : _tarjetaFinanciera(),
      alertas: _tiraAlertas(),
      // 1.39: el Par Operativo también es del
      // entrenador (Turnos de hoy | Datos para
      // transferir); en su estado cero la vista lo
      // pinta dentro de la tarjeta honesta.
      parOperativo: _parOperativo(),
      onPersonalizar: _personalizarEstacion,
      onTurnosHoy: () => _ir(const HubTurnosScreen()),
    ).secciones();
  }



  /// 1.39 (principal nueva, híbrido): el PAR OPERATIVO —
  /// las dos puertas de trabajo diario del mostrador en
  /// una sola tarjeta dividida por un filete: «Turnos de
  /// hoy» (el hub de turnos) y «Datos para transferir»
  /// (CAMPO-G16: el acceso directo del staff a las
  /// tarjetas, que hasta la 1.38 vivía suelto al final
  /// del scroll). Siempre visible para ambos roles; sin
  /// tarjetas configuradas, la celda de datos no existe
  /// y «Turnos de hoy» ocupa el ancho entero (cero
  /// huecos, R4). Las keys de ambas puertas se conservan
  /// de la 1.38 ('hoy-turnos' y 'home-datos-transferir').
  Widget _parOperativo() {
    final hayDatos = hayDatosTransferencia(
        _datosTransferencia['bandec'] ?? '',
        _datosTransferencia['bpa'] ?? '');
    return Tarjeta(
      padding: EdgeInsets.zero,
      // IntrinsicHeight: el Row con stretch vive dentro
      // del ListView del Mostrador (alto sin cota) —
      // sin la cota intrínseca el layout revienta.
      child: IntrinsicHeight(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: _celdaParOperativo(
                key: const ValueKey('hoy-turnos'),
                icono: Icons.schedule_rounded,
                etiqueta: 'Turnos de hoy',
                onTap: () => _ir(const HubTurnosScreen()),
              ),
            ),
            if (hayDatos) ...[
              Container(width: 1, color: AppColores.borde(context)),
              Expanded(
                child: _celdaParOperativo(
                  key: const ValueKey('home-datos-transferir'),
                  icono: Icons.account_balance_rounded,
                  etiqueta: 'Datos para transferir',
                  onTap: _mostrarDatosTransferir,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _celdaParOperativo({
    required Key key,
    required IconData icono,
    required String etiqueta,
    required VoidCallback onTap,
  }) {
    return InkWell(
      key: key,
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.all(AppEspacio.md),
        child: Row(
          children: [
            Icon(icono, size: 20, color: AppColores.naranja),
            const SizedBox(width: AppEspacio.sm),
            Expanded(
              child: Text(etiqueta,
                  style: AppTexto.cuerpo
                      .copyWith(fontWeight: FontWeight.w600),
                  maxLines: 2),
            ),
            Icon(Icons.chevron_right_rounded,
                size: 18,
                color: AppColores.textoSecundario(context)),
          ],
        ),
      ),
    );
  }

  /// Texto del rol sin emojis (v1.1: iconos Material).
  String _rolSimple() {
    if (_auth.isOwner) return 'Dueño';
    if (_auth.isAdmin) return 'Administrador';
    return 'Entrenador';
  }

  
  /// v1.3.3: cabecera compacta con avatar (Ajustes), iconos de
  /// sincronización (badge), actividad (badge) y ayuda, más
  /// saludo, chip de rol, fecha/turno y SyncPill.
  /// Rediseño Argón (vista principal): un solo banner de sync.
  /// Si coexisten fallo y aviso, se muestra solo el de fallo
  /// (rojo, con toque a la cola y X que descarta SOLO el error);
  /// al descartarlo reaparece el aviso. El fallo gana onTap a
  /// la cola (hallazgo de código Argón: la tarjeta roja no
  /// respondía al toque, mientras la amarilla sí).
  /// Yunque 2.34 (B-3): banner de base local no disponible.
  /// Misma gramática visual que el banner de fallo de sync,
  /// pero SIN botón de cerrar: no debe poder ocultarse
  /// mientras las cargas sigan fallando (desaparece solo
  /// cuando una carga sale bien). Ofrece la salida guiada:
  /// reintentar aquí mismo; si el fallo persiste, importar
  /// el respaldo desde Ajustes.
  Widget _bannerFalloBase() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(
          AppEspacio.lg, AppEspacio.md, AppEspacio.lg, 0),
      child: Tarjeta(
        color: AppColores.error.withValues(alpha: 0.12),
        child: Row(
          children: [
            const Icon(Icons.storage_rounded, color: AppColores.error),
            const SizedBox(width: AppEspacio.sm),
            const Expanded(
              child: Text(
                'La base de datos de este teléfono no se pudo abrir. '
                'Los números de esta pantalla pueden salir en cero '
                'porque tus datos no se pudieron leer. Si el fallo '
                'sigue tras reintentar, importa tu respaldo desde '
                'Ajustes.',
                style: AppTexto.secundario,
              ),
            ),
            TextButton(
              onPressed: () => _cargar(forceRefresh: true),
              child: const Text('Reintentar'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _bannerSync() {
    if (_falloSync != null) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(
            AppEspacio.lg, AppEspacio.md, AppEspacio.lg, 0),
        child: Tarjeta(
          color: AppColores.error.withValues(alpha: 0.12),
          onTap: () => _ir(const ColaScreen()),
          child: Row(
            children: [
              const Icon(Icons.sync_problem_rounded,
                  color: AppColores.error),
              const SizedBox(width: AppEspacio.sm),
              Expanded(
                child: Text(
                  // 1.36 H-B1 (136-334): el banner dice el
                  // fallo guardado; el genérico es el respaldo.
                  (_falloSync != null && _falloSync!.isNotEmpty)
                      ? _falloSync!
                      : 'La sincronización falló. Revisa tu conexión e inténtalo de nuevo.',
                  style: AppTexto.secundario,
                ),
              ),
              IconButton(
                icon: const Icon(Icons.close_rounded, size: 18),
                onPressed: () => setState(() {
                  _falloSync = null;
                  // 1.39 (GD-12): el descarte se recuerda
                  // por el sello del aviso vigente — la
                  // siembra del error persistido no lo
                  // resucita en cada recarga.
                  _falloSyncDescartadoTs =
                      SyncEngine.instance.currentStatus.avisoSyncTs;
                }),
              ),
            ],
          ),
        ),
      );
    }
    if (_avisoSync != null) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(
            AppEspacio.lg, AppEspacio.md, AppEspacio.lg, 0),
        child: Tarjeta(
          color: AppColores.alerta.withValues(alpha: 0.12),
          // 1.24 Bloque 5 (auditoría de botones #4): la tarjeta
          // promete «Toca para sincronizar ahora» — ahora el
          // toque DISPARA la sincronización de verdad y luego
          // abre la Cola, donde se ve el progreso (antes solo
          // navegaba y había que tocar por segunda vez dentro).
          onTap: () {
            unawaited(SyncEngine.instance.run(forzar: true));
            _ir(const ColaScreen());
          },
          child: Row(
            children: [
              const Icon(Icons.warning_amber_rounded,
                  color: AppColores.alerta),
              const SizedBox(width: AppEspacio.sm),
              Expanded(
                child: Text(
                  '$_avisoSync\nToca para sincronizar ahora',
                  style: AppTexto.secundario,
                ),
              ),
            ],
          ),
        ),
      );
    }
    return const SizedBox.shrink();
  }





  // Yunque 1.36 (C4-01): la línea larga de frescura del
  // espejo se jubila entera — su único llamador era la
  // tarjeta del entrenador y la frescura ya se dice una
  // sola vez en la línea de contexto.

  /// Campo 1.35 (2026-11-17): la frescura de la línea
  /// de contexto en su forma corta («act. 14:43») — la
  /// composición aprobada por Jc la dice UNA sola vez
  /// en la pantalla, en esa línea, y fuera de la
  /// tarjeta del dinero. Sin sync previo se dice tal
  /// cual: «sin sincronizar».
  String _textoActCorto() {
    final s = SyncEngine.instance.currentStatus;
    // 1.39 (Argón GSYNC-TOTAL GS-10, pata 1): la hora es
    // la de la última BAJADA real (pull limpio o sync
    // completa buena), no solo la del push limpio:
    // ultimoSincronizado solo lo escribe marcarSincronizado
    // desde el push, y un teléfono que solo baja enseñaba
    // una hora vieja — o «sin sincronizar» — con el espejo
    // fresco; y un push limpio con la bajada rota enseñaba
    // la hora de hoy sobre un espejo desactualizado.
    final ultimo = s.ultimaBajada ?? s.ultimoSincronizado ?? s.lastOk;
    if (ultimo == null) return 'sin sincronizar';
    return textoActCorto(ultimo, ahoraUtcReal());
  }


  /// 1.36 (136-1082, decisión de Jc 2026-11-18): la
  /// tarjeta del entrenador («Mi Turno Hoy») se OCULTA
  /// cuando no hay nada que atender — la regla de la
  /// casa «en cero no aparece» (2026-11-14) aplicada a
  /// esta tarjeta, como ya manda en la Zona 1 del dueño
  /// (en doble cero no ocupa tarjeta). «Nada que
  /// atender» es exacto: TODAS las cifras en cero
  /// (cobrado hoy, a entregar en CUP y en USD, pagaron
  /// el mes), sin turnos pasados sin resolver y con el
  /// turno de hoy ya cerrado. Sin turno registrado hoy
  /// la tarjeta QUEDA: «Abrir turno» es lo que hay que
  /// atender al empezar el día. Un turno abierto o sin
  /// cerrar también la conserva (cerrarlo es lo que hay
  /// que atender). Con la tarjeta oculta, Mi Turno y Mi
  /// Nómina siguen a un toque en el Pilar Negocio y el
  /// Hub de Turnos conserva su «Abrir turno».
  bool get _miTurnoEnCero {
    if (_cobradoHoy != 0 ||
        _pendiente != 0 ||
        _pendienteUsd != 0 ||
        _pagaronMes != 0) {
      return false;
    }
    if (_turnosPendientes.isNotEmpty) return false;
    final t = _turnoActual;
    if (t == null) return false;
    final estado = '${t['estado'] ?? ''}';
    return estado != 'abierto_local' &&
        estado != 'abierto_sincronizado' &&
        estado != 'no_cerrado';
  }

  /// v1.3.3: tarjeta financiera contextual por rol.
  /// Entrenador: "Mi Turno Hoy" con cobrado hoy + pendiente a
  /// entregar + botón "Cerrar turno". Rediseño Argón: cabecera
  /// en una línea con chip de estado + 2x2 + fila nómina/acción.
  /// Dueño: "Estadísticas Rápidas" (antes "Pulso del Día") con cobrado
  /// hoy (-> Dashboard) + por recoger (-> Pendiente) + alerta de
  /// turnos sin reporte.
  /// v1.4.0 (Jc): ambas tarjetas muestran "Pagaron el mes" (clientes
  /// únicos del mes, misma definición que la nómina) con su base:
  /// el entrenador la ve × su tarifa y el dueño ×300.
  /// v1.8.0 (bug de campo): la tarjeta del entrenador ya NO es un
  /// solo botón a Mi Turno: cada dato navega a SU detalle, como
  /// la del dueño — «Cobrado hoy» y «A entregar» a Mi Turno (ahí
  /// viven su detalle y el desglose de pendiente), «Pagaron el
  /// mes» al listado PagaronMesScreen y «Mi base del mes» a la
  /// Nómina (que por rol muestra su resumen). La cabecera
  /// «Mi Turno Hoy» sigue llevando a Mi Turno.
  /// 1.35 (M-8): la tarjeta del ENTRENADOR («Mi Turno Hoy»)
  /// no fue auditada por la pieza del Mostrador y quedó
  /// como estaba en la 1.35–1.38; la 1.39 la recompone
  /// (ver el comentario siguiente).
  /// La tarjeta del entrenador «Mi Turno Hoy».
  ///
  /// 1.39 (principal nueva, híbrido): la composición
  /// cambia sin tocar un solo dato ni destino —
  /// (1) la banda de turnos sin cerrar sube ENCIMA de
  /// la tarjeta (es lo primero que el entrenador debe
  /// ver, no el pie de su tarjeta); (2) las cuatro
  /// cifras van en rejilla 2×2 con filetes, con la
  /// mitigación de Gemini: flecha/superficie SOLO en
  /// las celdas pulsables — «Cobrado hoy» sigue plano,
  /// sin flecha ni fondo, como manda T116; «A entregar»
  /// lleva el tinte ámbar suave de «efectivo
  /// esperando»; (3) el botón de acción del turno
  /// (Abrir/Cerrar) sube a la CABECERA, junto al chip
  /// del turno; (4) «Mi nómina» queda como pie a ancho
  /// completo; (5) el botón ancho «Turnos de hoy» SALE
  /// de la tarjeta: esa puerta vive en el Par Operativo
  /// de debajo, siempre visible también en cero.
  Widget _tarjetaFinanciera() {
      final chip = _chipTurnoCompacto();
      final accion = _botonAccionTurno();
      // 1.24 Bloque 3 (H-6): can_view_payroll manda la
      // VISIBILIDAD del pie de nómina: sin la clave el
      // botón se oculta en silencio, no se avisa.
      final puedeNomina =
          _auth.isOwner || PermisosEntrenador().canViewPayroll;
      final tinteEntregar = AppColores.alerta.withValues(
          alpha: Theme.of(context).brightness == Brightness.dark
              ? 0.10
              : 0.16);
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // La banda de turnos sin cerrar, ENCIMA de la
          // tarjeta (devuelve shrink cuando no hay).
          _turnosPendientesCard(),
          Tarjeta(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: InkWell(
                        borderRadius:
                            BorderRadius.circular(AppRadio.md),
                        onTap: () => _ir(const MiTurnoScreen()),
                        // 1.23 B11: el área tocable de la
                        // cabecera mide 48 con el contenido
                        // centrado (el dibujo no cambia).
                        child: ConstrainedBox(
                          constraints:
                              const BoxConstraints(minHeight: 48),
                          child: Center(
                            child: Row(
                              children: [
                                Icon(Icons.schedule_rounded,
                                    size: 18,
                                    color: AppColores.textoSecundario(
                                        context)),
                                const SizedBox(width: 8),
                                const Flexible(
                                  child: Text('Mi Turno Hoy',
                                      maxLines: 1,
                                      overflow:
                                          TextOverflow.ellipsis,
                                      style: AppTexto.subtitulo),
                                ),
                                const SizedBox(width: 4),
                                Icon(Icons.chevron_right_rounded,
                                    color: Colors.grey, size: 18),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                    if (chip != null) ...[
                      const SizedBox(width: AppEspacio.sm),
                      chip,
                    ],
                  ],
                ),
                // 1.39 (Argón M1-04): la acción del turno
                // baja a su PROPIA fila, alineada a la
                // derecha. En la misma fila que el título,
                // a 360 dp el título quedaba estrangulado
                // a ~20 dp entre el chip de estado y el
                // botón («Mi Turno…» ilegible con el turno
                // abierto, el estado que más importa).
                if (accion != null) ...[
                  const SizedBox(height: AppEspacio.xs),
                  Align(
                    alignment: Alignment.centerRight,
                    child: accion,
                  ),
                ],
                // 1.39 (Argón M1-03c): la ausencia de turno
                // no leída se DICE, no se disfraza de «sin
                // turno» (y sin botón de abrir: ver
                // _botonAccionTurno).
                if (_turnoSinLeer && _turnoActual == null) ...[
                  const SizedBox(height: AppEspacio.xs),
                  // 1.39 (Hydrogen H-11, adjudicado): la
                  // línea ofrece su reintento — antes solo
                  // informaba y el chip de acción se
                  // suprimía en este estado.
                  Row(
                    children: [
                      const Expanded(
                        child: Text(
                          'No se pudo leer el turno de hoy.',
                          style: AppTexto.metadato,
                        ),
                      ),
                      TextButton(
                        onPressed: () =>
                            _cargar(forceRefresh: true),
                        style: TextButton.styleFrom(
                          padding: EdgeInsets.zero,
                          minimumSize: Size.zero,
                          tapTargetSize:
                              MaterialTapTargetSize.shrinkWrap,
                        ),
                        child: const Text('Reintentar'),
                      ),
                    ],
                  ),
                ],
                const SizedBox(height: AppEspacio.sm),
                // Yunque 1.36 (C4-01): la frescura de sync
                // se dice UNA sola vez en la pantalla, en
                // la línea de contexto (home-act).
                // --- Rejilla 2×2 con filetes ---
                IntrinsicHeight(
                  child: Row(
                    crossAxisAlignment:
                        CrossAxisAlignment.stretch,
                    children: [
                      // T116 (F1-15): «Cobrado hoy» NO es
                      // tocable por separado — plano, sin
                      // flecha ni superficie (mitigación
                      // de Gemini).
                      Expanded(
                          child: _datoFinanciero(
                              'Cobrado hoy',
                              fmtMonto(_cobradoHoy),
                              AppColores.exitoTexto(context))),
                      Container(
                          width: 1,
                          color: AppColores.borde(context)),
                      // 1.27 (campo Duany): «A entregar» SÍ
                      // es tocable y abre el detalle de SU
                      // pendiente (no Mi Turno). Sin
                      // telegram_id no hay detalle que
                      // abrir: queda la celda simple, con
                      // el mismo tinte.
                      Expanded(
                          child: _auth.telegramId == null
                              ? Container(
                                  padding: const EdgeInsets.all(
                                      AppEspacio.sm),
                                  decoration: BoxDecoration(
                                    color: tinteEntregar,
                                    borderRadius:
                                        BorderRadius.circular(
                                            AppRadio.sm),
                                  ),
                                  child: _datoFinanciero(
                                      'A entregar',
                                      fmtMonto(_pendiente),
                                      AppColores.alertaTexto(
                                          context),
                                      detalle: _pendienteUsd > 0
                                          ? '+ ${fmtMonto(_pendienteUsd)} USD'
                                          : null),
                                )
                              : _datoFinancieroTappable(
                                  'A entregar',
                                  fmtMonto(_pendiente),
                                  AppColores.alertaTexto(context),
                                  () => _ir(DetallePendienteScreen(
                                      trainerId: _auth.telegramId!,
                                      nombre: _auth.displayName)),
                                  detalle: _pendienteUsd > 0
                                      ? '+ ${fmtMonto(_pendienteUsd)} USD'
                                      : null,
                                  fondo: tinteEntregar)),
                    ],
                  ),
                ),
                const Divider(height: AppEspacio.md),
                IntrinsicHeight(
                  child: Row(
                    crossAxisAlignment:
                        CrossAxisAlignment.stretch,
                    children: [
                      Expanded(
                          child: _datoFinancieroTappable(
                              'Pagaron el mes',
                              '$_pagaronMes',
                              AppColores.naranja,
                              () =>
                                  _ir(const PagaronMesScreen()))),
                      // 1.39 (Argón M1-07): la celda «Mi
                      // base del mes» navega a la nómina:
                      // manda el MISMO permiso que el pie
                      // «Mi nómina» (can_view_payroll). Sin
                      // permiso, la fila deja solo «Pagaron
                      // el mes» a ancho completo — ni la
                      // puerta muerta ni el hueco de su
                      // mitad.
                      // 1.39 (Hydrogen H-08, adjudicado): y
                      // abre la MISMA pantalla que el pie —
                      // la celda iba a NominaScreen (la del
                      // dueño) y el botón «Mi nómina» a
                      // MiNominaScreen (la suya): dos
                      // pantallas casi homónimas para el
                      // mismo dato y el mismo permiso. La
                      // puerta única del entrenador es la
                      // suya.
                      if (puedeNomina) ...[
                        Container(
                            width: 1,
                            color: AppColores.borde(context)),
                        Expanded(
                            child: _datoFinancieroTappable(
                                'Mi base del mes (×$_tarifaMes)',
                                fmtMonto(_pagaronMes * _tarifaMes),
                                AppColores.exitoTexto(context),
                                () =>
                                    _ir(const MiNominaScreen()))),
                      ],
                    ],
                  ),
                ),
                // v1.12.0 (B3): vista previa de nómina en
                // vivo, como pie a ancho completo.
                // T116 (F1-14): el destino se llama igual
                // siempre («Mi nómina»).
                if (puedeNomina) ...[
                  const SizedBox(height: AppEspacio.sm),
                  SizedBox(
                    width: double.infinity,
                    child: OutlinedButton.icon(
                      icon: const Icon(
                          Icons.account_balance_wallet_rounded,
                          size: 18),
                      label: const Text('Mi nómina'),
                      onPressed: () =>
                          _ir(const MiNominaScreen()),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      );
  }

  /// La clave de la bandeja «Por Decidir» embebida en
  /// la Zona 2 del Mostrador. Al ser GlobalKey, la
  /// bandeja conserva su estado (su foto y sus conteos
  /// ya cargados) cuando la tarjeta que la acoge
  /// aparece o desaparece según haya algo que atender.
  /// Campo 1.35 (2026-11-17): la clave nació como
  /// destino del scroll de M-4 (el «por recoger» del
  /// titular bajaba hasta Por Decidir); la composición
  /// aprobada jubila ese scroll — «por recoger» abre el
  /// detalle de entregas pendientes (PendienteScreen,
  /// ver _zonaDinero), como pedía Jc en campo («¿y por
  /// qué no lleva a los detalles de entregas
  /// pendientes que hay?»).
  final _clavePorDecidir = GlobalKey();

  /// Campo 1.35 (2026-11-17): ¿tiene la bandeja «Por
  /// Decidir» algo visible? Lo reporta ella misma
  /// (alCambiarContenido de BandejaPorDecidir); la
  /// tarjeta de la Zona 2 solo existe si la bandeja o
  /// las filas de atención traen algo.
  bool _bandejaTiene = false;

  /// E3-G (G-A): el total de decisiones verificadas de
  /// la bandeja (alCambiarConteo de BandejaPorDecidir):
  /// la cabecera del bloque Acción suma bandeja +
  /// Buzón + avisos de WhatsApp sin duplicar la foto
  /// de la bandeja en Home.
  int _bandejaConteo = 0;

  /// Campo 1.35 (2026-11-17): etiqueta de zona de la
  /// composición aprobada por Jc — rótulo breve en
  /// mayúsculas sobre cada tarjeta («1 · EL DINERO DE
  /// HOY» / «2 · REQUIERE TU ACCIÓN» / «3 · TU SEMANA
  /// Y TU MES»): el orden de la pantalla dicho en voz
  /// baja, sin tarjeta propia.
  /// 1.38 (restauración del diseño): la numeración
  /// literal vuelve — la 1.37 (HOME-D3) la retiró por
  /// idea de Argón y Jc pidió de vuelta el diseño
  /// anterior (2026-11-20).
  Widget _etiquetaZona(String texto, {Key? key}) {
    return Padding(
      key: key,
      padding: const EdgeInsets.fromLTRB(
          AppEspacio.xs, 0, AppEspacio.xs, AppEspacio.sm),
      child: Text(
        texto.toUpperCase(),
        style: AppTexto.metadato.copyWith(
          fontWeight: FontWeight.w700,
          letterSpacing: 1.1,
          color: AppColores.textoSecundario(context),
        ),
      ),
    );
  }

  /// Campo 1.35 (2026-11-17): Zona 1 de la composición
  /// aprobada por Jc — «El dinero de hoy». Sustituye al
  /// titular grafito de la 1.35 (M-8), rechazado por Jc
  /// en campo («esta sección es un desastre»): una
  /// tarjeta normal de la casa con UNA cifra grande —
  /// lo cobrado hoy (toca → Dashboard) —, su desglose
  /// SIN ceros («Todo en efectivo» / «Todo por
  /// transferencia» con un solo método; «En mano X ·
  /// En cuenta Y» solo si hay de ambos) y, separado por
  /// una línea, lo pendiente por recoger en ámbar como
  /// PUERTA al detalle de entregas pendientes
  /// (PendienteScreen: quién tiene cuánto por
  /// entrenador). En doble cero —nada cobrado y nada
  /// por recoger— la zona NO existe: lo que está en
  /// cero no ocupa tarjeta (regla dura de Jc). La
  /// frescura ya no vive aquí: se dice una sola vez en
  /// la línea de contexto («act.»). La barra del dinero
  /// se jubila con el titular: medía el reparto de lo
  /// cobrado hoy por método (denominador = cobrado de
  /// hoy) y ese dato lo dice ahora el desglose en
  /// palabras, sin barra que se lea como progreso.
  /// Yunque 1.36 (C4-02): la Zona 1 no tiene contenido
  /// con las tres cifras en cero — el mismo predicado
  /// con el que [_zonaDinero] devolvía el shrink. Quien
  /// compone la portada lo consulta para pasar null a la
  /// vista y que la sección no exista (sin la banda
  /// vacía de Padding + cascada).
  bool get _zonaDineroVacia =>
      _cobradoHoy <= 0 && _porRecoger <= 0 && _pendienteUsd <= 0;

  /// 1.39 (principal nueva, híbrido): la Zona 1 pasa de
  /// UNA tarjeta con divisor a DOS módulos — «Cobrado
  /// hoy» y «Por recoger» — en mosaico 62/38 cuando el
  /// pendiente es solo CUP; si el pendiente trae USD
  /// (dos monedas en el módulo estrecho), el mosaico se
  /// APILA en dos módulos compactos a ancho completo en
  /// vez de achicar la fuente (mitigación de Gemini:
  /// la cifra protagonista nunca se encoge). Con un
  /// solo dato, su módulo ocupa el ancho entero. Las
  /// llaves y los destinos no cambian: 'hoy-dinero'
  /// sobre el módulo de cobrado (→ Panel del negocio) y
  /// 'hoy-por-recoger' sobre el módulo del pendiente
  /// (→ Entregas pendientes).
  Widget _zonaDinero() {
    final hayCobrado = _cobradoHoy > 0;
    final hayPendiente = _porRecoger > 0 || _pendienteUsd > 0;
    if (!hayCobrado && !hayPendiente) {
      return const SizedBox.shrink();
    }
    Widget moduloCobrado() => Tarjeta(
          key: const ValueKey('hoy-dinero'),
          // 1.39 (Argón M1-06): la tarjeta ENTERA es la
          // puerta al Dashboard, como su hermana
          // «Por recoger» — antes solo la cifra era
          // tocable y el resto de la tarjeta era zona
          // muerta al dedo (la mayoría de su superficie).
          onTap: () => _ir(const DashboardScreen()),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  const Text('Cobrado hoy',
                      style: AppTexto.secundario),
                  const Spacer(),
                  Icon(Icons.chevron_right_rounded,
                      size: 22,
                      color: AppColores.textoSecundario(context)),
                ],
              ),
              // La cifra conserva su forma de la
              // 1.36/1.38 (36/w800 en naranja) y va
              // SOLA: con la palabra «cobrados» al
              // lado, la fila desbordaba 16 px en la
              // celda del 62 % a 420 dp con una cifra
              // de 6 dígitos (cazado por la Jornada
              // S-10 sobre la Home ensamblada con
              // datos). El rótulo ya dice «Cobrado
              // hoy» y el desglose de debajo lleva el
              // contexto (efectivo/transferencia: el
              // cobrado de hoy es CUP por construcción;
              // el USD de la casa vive en el pendiente).
              Text(fmtMonto(_cobradoHoy),
                  style: AppTexto.display.copyWith(
                      fontSize: 36,
                      height: 1.0,
                      fontWeight: FontWeight.w800,
                      color: AppColores.naranja)),
              const SizedBox(height: AppEspacio.xs),
              Text.rich(
                TextSpan(
                  style: AppTexto.secundario,
                  children: [
                    if (_cobradoHoyTr <= 0) ...[
                      const TextSpan(text: 'Todo en '),
                      TextSpan(
                          text: 'efectivo',
                          style: TextStyle(
                              fontWeight: FontWeight.w600,
                              color: AppColores.texto(context))),
                    ] else if (_cobradoHoyEf <= 0) ...[
                      const TextSpan(text: 'Todo por '),
                      TextSpan(
                          text: 'transferencia',
                          style: TextStyle(
                              fontWeight: FontWeight.w600,
                              color: AppColores.texto(context))),
                    ] else ...[
                      const TextSpan(text: 'En mano '),
                      TextSpan(
                          text: fmtMonto(_cobradoHoyEf),
                          style: TextStyle(
                              fontWeight: FontWeight.w600,
                              color: AppColores.texto(context))),
                      const TextSpan(text: ' · En cuenta '),
                      TextSpan(
                          text: fmtMonto(_cobradoHoyTr),
                          style: TextStyle(
                              fontWeight: FontWeight.w600,
                              color: AppColores.texto(context))),
                    ],
                  ],
                ),
              ),
            ],
          ),
        );
    Widget moduloPendiente() => Tarjeta(
          key: const ValueKey('hoy-por-recoger'),
          // El módulo del pendiente viste el tinte ámbar
          // suave de la casa: el color significa «efectivo
          // esperando», como en la fila de arqueo.
          color: AppColores.alerta.withValues(
              alpha: Theme.of(context).brightness == Brightness.dark
                  ? 0.10
                  : 0.16),
          // 1.39 (Hydrogen H-03, adjudicado): la tarjeta
          // ENTERA es la puerta, vía Tarjeta.onTap como su
          // hermana «Cobrado hoy» (M1-06 se le aplicó a
          // ella y no a esta) — antes el InkWell vivía
          // DENTRO del acolchado de la tarjeta y su
          // perímetro era zona muerta al dedo.
          onTap: () => _ir(const PendienteScreen()),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Text('Por recoger',
                        style: AppTexto.secundario),
                    Text(
                      _porRecoger > 0
                          ? '${fmtMonto(_porRecoger)} CUP'
                          : '${fmtMonto(_pendienteUsd)} USD',
                      style: AppTexto.subtitulo.copyWith(
                          fontWeight: FontWeight.w700,
                          color: AppColores.alertaTexto(context)),
                    ),
                    // 1.39 (Hydrogen H-03, adjudicado):
                    // subtítulo CORTO en el mosaico — el
                    // largo («ver entregas pendientes»)
                    // envolvía 4-5 líneas en la columna
                    // del 38 % y estiraba el módulo
                    // hermano; el detalle vive en su
                    // pantalla, que es la lista de
                    // entregas pendientes misma.
                    Text(
                      'En mano de entrenadores'
                      '${_porRecoger > 0 && _pendienteUsd > 0 ? ' · + ${fmtMonto(_pendienteUsd)} USD' : ''}',
                      style: AppTexto.metadato,
                    ),
                  ],
                ),
              ),
              Icon(Icons.chevron_right_rounded,
                  size: 22,
                  color: AppColores.textoSecundario(context)),
            ],
          ),
        );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _etiquetaZona('1 · El dinero de hoy',
            key: const ValueKey('hoy-zona-dinero')),
        if (hayCobrado && hayPendiente &&
            (_pendienteUsd > 0 ||
                MediaQuery.sizeOf(context).width < 380)) ...[
          // Apilado: el pendiente con USD no cabe honesto
          // en el 38 % sin achicar la cifra.
          // 1.39 (Argón M1-06): en pantallas estrechas
          // (< 380 dp) también se apila: en el 38 % de
          // 360 dp (~115 dp útiles) la línea «En mano de
          // los entrenadores · ver entregas pendientes»
          // quedaba en 4-5 líneas ilegibles.
          moduloCobrado(),
          const SizedBox(height: AppEspacio.md),
          moduloPendiente(),
        ] else if (hayCobrado && hayPendiente)
          IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(flex: 62, child: moduloCobrado()),
                const SizedBox(width: AppEspacio.md),
                Expanded(flex: 38, child: moduloPendiente()),
              ],
            ),
          )
        else if (hayCobrado)
          moduloCobrado()
        else
          moduloPendiente(),
      ],
    );
  }

  /// Zona 3 «Tu mes». Campo 1.35: la zona va ARRIBA y
  /// ABIERTA, sin plegar (M-1 jubilada por veredicto de
  /// Jc). 1.39 (principal nueva, híbrido — pieza de la
  /// Propuesta 2 de Gemini): las dos mini-celdas lado a
  /// lado pasan a TABLA de 2 filas en una sola tarjeta:
  /// etiqueta y detalle a la izquierda, la cifra a la
  /// derecha en su forma de siempre (21/w800 naranja),
  /// chevron al final. Mismos destinos con los mismos
  /// toques: «Pagaron el mes» → PagaronMesScreen y
  /// «Pago de entrenadores» → NominaScreen. Sin enlace
  /// a Actividad (CAMPO-16 sigue: la única puerta es el
  /// botón de cabecera `marco-actividad`).
  Widget _zonaPulso() {
    final pct = porcentajeSaludMes(_pagaronMes, _activosMes);
    // 1.39 (Hydrogen H-02, adjudicado): la zona se parte
    // POR FILA con la gramática de cero del resto de la
    // principal — una métrica leída en cero no pinta su
    // fila como fila de datos solo porque la otra traiga
    // cifra. La fila sin leer SÍ se pinta: un fallo de
    // lectura no es un cero (M1-03a) y su detalle lo dice.
    // La compuerta de la zona (informe) ya exige que al
    // menos una de las dos filas exista.
    final mostrarPagaron = _pagaronMes > 0 || _pagaronMesSinLeer;
    final mostrarNeto =
        _pagoEntrenadoresNeto > 0 || _pagoEntrenadoresNetoSinLeer;
    // 1.39 (Hydrogen H-15, adjudicado): la onda de cada
    // fila se recorta con el radio de SU posición en la
    // tarjeta (la Tarjeta no recorta a sus descendientes
    // y la onda rectangular se salía por las esquinas
    // redondeadas): arriba, abajo, o todo el redondo si
    // la fila va sola.
    const esquina = Radius.circular(AppRadio.lg);
    final radioPagaron = mostrarNeto
        ? const BorderRadius.only(
            topLeft: esquina, topRight: esquina)
        : const BorderRadius.all(esquina);
    final radioNeto = mostrarPagaron
        ? const BorderRadius.only(
            bottomLeft: esquina, bottomRight: esquina)
        : const BorderRadius.all(esquina);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // DES-PR-04 (aprobada por Jc 2026-11-21): la
        // etiqueta dice lo que la zona ES — tras salir la
        // mini-gráfica de 7 días solo quedan celdas del
        // MES: «3 · Tu mes».
        _etiquetaZona('3 · Tu mes',
            key: const ValueKey('hoy-zona-pulso')),
        Tarjeta(
          key: const ValueKey('hoy-pulso'),
          padding: EdgeInsets.zero,
          child: Column(
            children: [
              if (mostrarPagaron)
              _filaPulso(
                titulo: 'Pagaron el mes',
                // 1.39 (Argón M1-03a): si el conteo no se
                // pudo leer, el detalle lo dice — la cifra
                // asentada es la última buena y no se
                // presenta como fresca.
                detalle: _pagaronMesSinLeer
                    ? 'No se pudo leer el conteo del mes'
                    : _activosMes > 0
                        ? '${pct ?? 0} % de $_activosMes activos'
                        : 'sin activos cargados',
                cifra: '$_pagaronMes',
                alTocar: () => _ir(const PagaronMesScreen()),
                // 1.39 (Hydrogen H-11, adjudicado): sin
                // leer, la fila ofrece reintentar la carga
                // en su propia superficie — antes su toque
                // solo navegaba a la pantalla del mes.
                alReintentar: _pagaronMesSinLeer
                    ? () => _cargar(forceRefresh: true)
                    : null,
                radio: radioPagaron,
              ),
              if (mostrarPagaron && mostrarNeto)
                const Divider(height: 1, indent: AppEspacio.lg),
              if (mostrarNeto)
              _filaPulso(
                titulo: 'Pago de entrenadores',
                // 1.39 (Hydrogen H-07, adjudicado): si el
                // neto no se pudo leer, el detalle lo dice
                // — la cifra asentada es la última buena,
                // como la fila del conteo (M1-03a).
                detalle: _pagoEntrenadoresNetoSinLeer
                    ? 'No se pudo leer el neto del mes'
                    : 'Estimado del mes · toca para la nómina',
                cifra: _pagoEntrenadoresNeto <= 0
                    ? '—'
                    : fmtMonto(_pagoEntrenadoresNeto),
                alTocar: () => _ir(const NominaScreen()),
                radio: radioNeto,
              ),
            ],
          ),
        ),
      ],
    );
  }

  /// Una fila de la tabla de «Tu mes»: título y detalle
  /// a la izquierda, la cifra a la derecha y el chevron
  /// de puerta. La fila entera es el toque.
  Widget _filaPulso({
    required String titulo,
    required String detalle,
    required String cifra,
    required VoidCallback alTocar,
    // 1.39 (Hydrogen H-11, adjudicado): reintento en la
    // propia fila cuando su dato no se pudo leer; null
    // en el estado normal (la fila no crece por un botón
    // que no hace falta).
    VoidCallback? alReintentar,
    // 1.39 (Hydrogen H-15, adjudicado): el radio de la
    // onda según la posición de la fila en la tarjeta.
    required BorderRadius radio,
  }) {
    return InkWell(
      onTap: alTocar,
      borderRadius: radio,
      child: Padding(
        padding: const EdgeInsets.symmetric(
            horizontal: AppEspacio.lg, vertical: AppEspacio.md),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(titulo,
                      style: AppTexto.cuerpo
                          .copyWith(fontWeight: FontWeight.w600)),
                  Text(detalle, style: AppTexto.metadato),
                  if (alReintentar != null)
                    Align(
                      alignment: Alignment.centerLeft,
                      child: TextButton(
                        onPressed: alReintentar,
                        style: TextButton.styleFrom(
                          padding: EdgeInsets.zero,
                          minimumSize: Size.zero,
                          tapTargetSize:
                              MaterialTapTargetSize.shrinkWrap,
                        ),
                        child: const Text('Reintentar'),
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(width: AppEspacio.md),
            Text(cifra,
                style: AppTexto.tituloPagina.copyWith(
                    fontSize: 21,
                    fontWeight: FontWeight.w800,
                    color: AppColores.naranja)),
            const SizedBox(width: AppEspacio.xs),
            Icon(Icons.chevron_right_rounded,
                size: 20,
                color: AppColores.textoSecundario(context)),
          ],
        ),
      ),
    );
  }

  /// 1.35 (M-5): el aviso de turnos sin reporte sale de
  /// la tarjeta de dinero (jubilada con M-1) y vive en la
  /// sección de Atención hoy, con su descarte durable
  /// intacto y su destino (Mi Día) sin cambiar.
  // v1.3.6 (ítem 4): el banner se puede descartar (X).
  // v1.6.0 (Jc): el descarte es DURABLE por instancia
  // (fecha+turno, en SharedPreferences): refrescar o reabrir
  // la app ya no lo revive; un turno NUEVO sin reporte sí
  // genera su aviso. Un solo icono de advertencia (el de la
  // izquierda); el texto ya no lleva el emoji ⚠️ duplicado.
  Widget _avisoTurnosSinReporte() {
    if (_turnosSinReporteVisibles.isEmpty) {
      return const SizedBox.shrink();
    }
    return InkWell(
          borderRadius:
              BorderRadius.circular(AppRadio.md),
          onTap: () =>
              _ir(const MiDiaScreen()),
          child: Container(
            // 1.23 B11: alto mínimo cómodo de 48 (con texto
            // de una línea quedaba en ~36).
            constraints: const BoxConstraints(minHeight: 48),
            padding: const EdgeInsets.symmetric(
                horizontal: AppEspacio.md,
                vertical: AppEspacio.sm),
            decoration: BoxDecoration(
              color: AppColores.alerta
                  .withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(
                  AppRadio.md),
            ),
            child: Row(
              children: [
                const Icon(
                    Icons.warning_amber_rounded,
                    size: 16,
                    color:
                        AppColores.alertaOscuro),
                const SizedBox(
                    width: AppEspacio.sm),
                Expanded(
                  child: Text(
                    // 1.36 H-B1 (136-336): plural real.
                    _turnosSinReporteVisibles.length == 1
                        ? '1 turno sin reporte: ${_turnosSinReporteVisibles.first}'
                        : '${_turnosSinReporteVisibles.length} turnos sin reporte: ${_turnosSinReporteVisibles.join(' y ')}',
                    style: AppTexto.secundario,
                  ),
                ),
                // 1.36 H-B1 (136-336): el cierre del aviso se
                // anuncia (tooltip + semántica).
                Semantics(
                  button: true,
                  label: 'Descartar aviso de turnos sin reporte',
                  child: Tooltip(
                    message: 'Descartar aviso',
                    child: InkWell(
                  borderRadius: BorderRadius.circular(AppRadio.lg),
                  onTap: () async {
                    // Descarta solo las instancias visibles ahora
                    // (clave por turno: la tarjeta solo volverá a
                    // listar los NO descartados); un turno nuevo
                    // sin reporte genera su propio aviso. v1.6.0:
                    // además se PERSISTE en SharedPreferences.
                    // Panel 1.6.0: la persistencia se ESPERA y el
                    // estado visual solo se aplica cuando la
                    // escritura ya completó (si el proceso muere
                    // justo tras tocar la X, el aviso NO revive
                    // por un descarte nunca guardado). Si la
                    // escritura falla, el aviso se queda visible
                    // en vez de darse por descartado.
                    final hoy = hoyHabanaIso();
                    final claves = _turnosSinReporteVisibles
                        .map((t) => claveDescarteSinReporte(hoy, t))
                        .toList();
                    final guardado =
                        await _guardarDescartesSinReporte(claves);
                    if (!guardado || !mounted) return;
                    setState(() {
                      _turnosSinReporteDescartados.addAll(claves);
                    });
                  },
                  child: const Padding(
                    // 1.23 B11: la X medía 24×24 (icono 16 +
                    // padding xs); el área tocable sube a
                    // 48×48 con el mismo icono.
                    padding: EdgeInsets.all(AppEspacio.lg),
                    child: Icon(Icons.close_rounded,
                        size: 16,
                        color: AppColores.alertaOscuro),
                  ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
  }

  /// v1.3.3: estado real del turno, desdoblado por el rediseño
  /// Argón en chip compacto (cabecera) + botón de acción (fila
  /// inferior). Misma lógica que el viejo _botonesTurno:
  /// - Sin turno hoy → acción "Abrir turno" (verde), sin chip.
  /// - Abierto → chip "Abierto ✓ HH:mm" + acción "Cerrar turno".
  /// - cerrado_sincronizado → chip "Cerrado ✓" (+ aviso si incidencias).
  /// - cerrado_local → chip "Cerrado ⏳" (+ aviso si incidencias).
  /// - no_cerrado → chip "Sin cerrar" (ver Turnos pendientes).
  /// - Estado desconocido → chip explícito, nunca botón de cierre.
  /// (v25) tiene_incidencias es columna aparte: el aviso se combina
  /// con el chip de estado, no es un estado propio.
  /// (texto, color) del estado REAL del turno de hoy según
  /// el registro (no el reloj), o null si hoy no hay turno
  /// registrado. Única fuente de los dos chips de turno
  /// (1.25 T08): antes la cabecera decía la franja del reloj
  /// («Turno mañana») y la tarjeta el estado real («Cerrado»)
  /// y podían contradecirse en la misma pantalla.
  /// 1.38 (restauración del diseño): vuelve el chip
  /// artesanal de la 1.36 con sus glifos (✓/⏳/⚠️) —
  /// la 1.37 (HOME-D10) lo había pasado a ChipEstado
  /// por significado con icono y el texto «· con
  /// incidencias»; Jc pidió de vuelta el diseño
  /// anterior (2026-11-20). Del HOME-D10 se conserva
  /// solo el arreglo de contraste del botón «Abrir
  /// turno» (fondo exitoOscuro, AA con texto blanco).
  (String, Color)? _estadoTurnoReal() {
    final t = _turnoActual;
    if (t == null) return null;
    final estado = '${t['estado'] ?? ''}';
    final tieneIncidencias = (t['tiene_incidencias'] as int?) == 1;
    final sufijoInc = tieneIncidencias ? ' ⚠️' : '';
    final horaAp = horaCorta('${t['hora_apertura'] ?? ''}');
    switch (estado) {
      case 'abierto_local':
      case 'abierto_sincronizado':
        // 1.39 (campo de Jc, 2026-11-23): el estado se
        // pinta del registro, pero si la hora de cierre
        // programada de la franja ya pasó y nadie cerró
        // el turno en la app, el chip lo dice tal cual —
        // «Sin cerrar» en alerta, como el estado
        // no_cerrado. «Abierto ✓» a las 12:35 con la
        // franja acabada a las 12:00 era mentira: las
        // 12:00 son el fin programado, no un cierre
        // automático (el cierre tardío posterior lo
        // sigue marcando el servicio, no este chip).
        if (turnoSinCerrarPasadaSuHora(t, ahoraHabana())) {
          return ('Sin cerrar', AppColores.alerta);
        }
        return ('Abierto ✓ $horaAp', AppColores.exito);
      case 'cerrado_sincronizado':
        return ('Cerrado ✓$sufijoInc', AppColores.exito);
      case 'cerrado_local':
        return ('Cerrado ⏳$sufijoInc', AppColores.alerta);
      case 'no_cerrado':
        return ('Sin cerrar', AppColores.alerta);
      default:
        AppLog.error('home', 'turno_estado_desconocido', d: estado);
        return ('Desconocido', AppColores.alerta);
    }
  }

  Widget? _chipTurnoCompacto() {
    final real = _estadoTurnoReal();
    if (real == null) return null;
    return _chipTurnoTexto(real.$1, real.$2);
  }

  Widget _chipTurnoTexto(String texto, Color color) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: AppEspacio.md, vertical: AppEspacio.sm),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: color.withValues(alpha: 0.4)),
      ),
      child: Text(texto,
          style: AppTexto.etiqueta.copyWith(color: color)),
    );
  }

  /// Botón de acción del turno para la fila inferior de la
  /// tarjeta del entrenador. Null cuando no hay acción (turno
  /// ya cerrado, sin cerrar o desconocido): en ese caso la
  /// nómina ocupa todo el ancho.
  Widget? _botonAccionTurno() {
    final t = _turnoActual;
    final estado = '${t?['estado'] ?? ''}';
    final procesando = _procesandoTurno;
    // 1.39 (Argón M1-03c): sin lectura no se ofrece «Abrir
    // turno» — un turno abierto no leído acabaría duplicado
    // al abrir otro encima.
    if (t == null && _turnoSinLeer) return null;
    if (t == null) {
      return ElevatedButton.icon(
        icon: const Icon(Icons.play_arrow_rounded, size: 18),
        label: Text(procesando ? 'Abriendo…' : 'Abrir turno'),
        style: ElevatedButton.styleFrom(
          // 1.37 (HOME-D10 · E10a): fondo exitoOscuro —
          // blanco sobre exito brillante daba 2,27:1;
          // sobre el oscuro pasa AA. Nunca blanco sobre
          // el verde brillante.
          backgroundColor: AppColores.exitoOscuro,
          foregroundColor: Colors.white,
        ),
        onPressed: procesando ? null : _abrirTurno,
      );
    }
    switch (estado) {
      case 'abierto_local':
      case 'abierto_sincronizado':
        return OutlinedButton.icon(
          // 1.36 H-B1 (136-332): icono de cierre, no de apertura.
          icon: const Icon(Icons.lock_rounded, size: 18),
          label: Text(procesando ? 'Procesando…' : 'Cerrar turno'),
          onPressed: procesando ? null : _cierreRapido,
        );
      default:
        return null;
    }
  }

  /// v1.3.3: sección "Turnos pendientes" (auditoría ChatGPT #2).
  /// Turnos abiertos de fecha/franja anteriores sin resolver.
  Widget _turnosPendientesCard() {
    final pend = _turnosPendientes;
    if (pend.isEmpty) return const SizedBox.shrink();
    return Container(
      // 1.39 (Argón M1-09): también aire por debajo — la
      // banda pegaba contra la tarjeta financiera que la
      // sigue, sin el respiro que sí tiene por arriba.
      margin: const EdgeInsets.only(
          top: AppEspacio.sm, bottom: AppEspacio.sm),
      padding: const EdgeInsets.all(AppEspacio.md),
      decoration: BoxDecoration(
        color: AppColores.alerta.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(AppRadio.md),
        border:
            Border.all(color: AppColores.alerta.withValues(alpha: 0.4)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.warning_amber_rounded,
                  size: 18, color: AppColores.alerta),
              const SizedBox(width: 8),
              Text('${pend.length} '
                  '${pend.length == 1 ? 'turno' : 'turnos'} sin cerrar',
                  style: AppTexto.secundario
                      .copyWith(fontWeight: FontWeight.w700)),
            ],
          ),
          const SizedBox(height: 8),
          // 1.39 (Hydrogen H-14, adjudicado): tope de 3
          // líneas + «… y N más» — la lista crecía sin
          // límite dentro de la tarjeta del entrenador y
          // podía empujar fuera todo lo demás; la
          // cabecera ya lleva el conteo total.
          for (final t in pend.take(3))
            Padding(
              padding: const EdgeInsets.only(bottom: AppEspacio.xs),
              child: Text(
                  '• ${t['fecha_turno']} · ${_nombreTurno('${t['turno']}')} '
                  '· abierto ${horaCorta('${t['hora_apertura']}')}',
                  style: AppTexto.secundario),
            ),
          if (pend.length > 3)
            Padding(
              padding: const EdgeInsets.only(bottom: AppEspacio.xs),
              child: Text('… y ${pend.length - 3} más',
                  style: AppTexto.secundario),
            ),
          const SizedBox(height: 4),
          const Text(
            'Se marcarán como "no cerrado" al abrir el turno actual.',
            style: AppTexto.metadato,
          ),
        ],
      ),
    );
  }

  String _nombreTurno(String t) {
    switch (t) {
      case 'manana':
        return 'mañana';
      case 'tarde':
        return 'tarde';
      case 'noche':
        return 'noche';
      default:
        return t;
    }
  }

  /// v1.3.3: abre el turno (idempotente, offline-first).
  Future<void> _abrirTurno() async {
    if (_procesandoTurno) return;
    // 1.24 Bloque 3: abrir turno cuelga de can_gestionar_turnos.
    if (!await permisoOperativoOkConRefresco(
        context, () => PermisosEntrenador().canGestionarTurnos, 'gestionar turnos')) {
      return;
    }
    setState(() => _procesandoTurno = true);
    try {
      // F9: al abrir se puede marcar a quién se cubre.
      final abiertoOk = await abrirTurnoConSuplente(context);
      if (!abiertoOk) {
        if (mounted) {
          setState(() => _procesandoTurno = false);
        }
        return;
      }
      if (mounted) {
        setState(() {
          _procesandoTurno = false;
        });
        await _cargar(forceRefresh: true);
      }
    } catch (e) {
      if (mounted) {
        setState(() => _procesandoTurno = false);
        AppLog.error('home', 'abrir_turno_fallo', d: '$e');
        mostrarSnack(context, 'No se pudo abrir el turno: ${mensajeErrorAmable(e)}', significado: SignificadoChip.error);
      }
    }
  }

  /// v1.3.3: cierre rápido en dos pasos (preparar → confirmar).
  /// Si hay pendientes, muestra el desglose honesto (CUP + USD por
  /// separado) con [Reintentar] y [Cerrar de todos modos].
  /// El reintento usa un bucle controlado (no recursión) porque
  /// _procesandoTurno bloquea la reentrada (auditoría ChatGPT #4).
  Future<void> _cierreRapido() async {
    if (_procesandoTurno) return;
    // 1.25 cierre (autoauditoría ronda 2): el cierre
    // rápido exige la misma compuerta que _abrirTurno
    // (can_gestionar_turnos); antes entraba directo.
    if (!await permisoOperativoOkConRefresco(
        context, () => PermisosEntrenador().canGestionarTurnos, 'gestionar turnos')) {
      return;
    }
    setState(() => _procesandoTurno = true);
    // Seguridad del diálogo "Sincronizando": solo se cierra si somos
    // nosotros quienes lo abrimos (auditoría ChatGPT: otros riesgos).
    var dialogoSyncAbierto = false;
    void cerrarDialogoSync() {
      if (dialogoSyncAbierto && mounted && Navigator.canPop(context)) {
        try {
          Navigator.of(context).pop();
        } catch (_) {}
        dialogoSyncAbierto = false;
      }
    }

    try {
      // Bucle de reintento: cada iteración sincroniza de nuevo.
      while (mounted) {
        // Diálogo "Sincronizando…" no cancelable.
        if (mounted) {
          showDialog(
            context: context,
            barrierDismissible: false,
            // 1.37 (HOME-D13): sobre DialogoApp.
            builder: (ctx) => DialogoApp(
              titulo: 'Cerrar turno',
              contenido: Row(
                children: [
                  const CircularProgressIndicator(),
                  const SizedBox(width: 16),
                  // 1.36 H-B3 (136-791): el diálogo dice la
                  // FASE real de la sync del cierre que
                  // publica TurnoService (antes «Sincronizando…»
                  // a secas, también cuando la corrida ya
                  // seguía en segundo plano).
                  Expanded(
                    child: StreamBuilder<String>(
                      stream: TurnoService.instance.fasesSyncCierre,
                      initialData: TurnoService.instance.faseSyncCierre,
                      builder: (_, snap) {
                        final t = textoFaseSyncCierre(snap.data ?? '');
                        return Text(t.isEmpty ? 'Sincronizando…' : t);
                      },
                    ),
                  ),
                ],
              ),
            ),
          );
          dialogoSyncAbierto = true;
        }
        final prep = await TurnoService.instance.prepararCierre();
        cerrarDialogoSync();
        if (!mounted) return;

        if (prep['ok'] != true) {
          mostrarSnack(context, 'No hay turno abierto.', significado: SignificadoChip.alerta);
          return;
        }

        final limpio = prep['limpio'] as bool? ?? false;
        final nPend = prep['pendientesCount'] as int? ?? 0;
        final cup = (prep['pendientesCup'] as num?)?.toDouble() ?? 0;
        final usd = (prep['pendientesUsd'] as num?)?.toDouble() ?? 0;
        final nRev = prep['revisionCount'] as int? ?? 0;
        final incompleto = prep['incompleto'] as bool? ?? false;
        final noCalc = prep['noCalculados'] as int? ?? 0;

        // 0=reintentar (continúa el loop), 1=forzar, 2=cancelar.
        var accion = 1;
        if (!limpio) {
          // Diálogo con desglose honesto por moneda.
          final partes = <String>[];
          if (cup > 0) partes.add('${fmtMonto(cup)} CUP');
          if (usd > 0) partes.add('${fmtMonto(usd)} USD');
          final montos =
              partes.isEmpty ? 'monto por calcular' : partes.join(' + ');
          final decision = await showDialog<int>(
            context: context,
            // 1.37 (HOME-D13): sobre DialogoApp.
            builder: (ctx) => DialogoApp(
              titulo: 'Cerrar turno',
              contenido: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Quedan $nPend operaciones sin subir '
                      '($montos).'),
                  if (nRev > 0) Text('$nRev necesitan revisión.'),
                  if (incompleto)
                    Text('⚠️ $noCalc no se pudieron valorar: '
                        'el total puede estar incompleto.'),
                  const SizedBox(height: 8),
                  const Text(
                    'Cerrar de todos modos registra el cierre con '
                    'incidencias; no significa que los pagos estén '
                    'confirmados.',
                    style: AppTexto.metadato,
                  ),
                ],
              ),
              acciones: [
                TextButton(
                    onPressed: () => Navigator.pop(ctx, 0),
                    child: const Text('Reintentar')),
                TextButton(
                    onPressed: () => Navigator.pop(ctx, 2),
                    child: const Text('Cancelar')),
                BotonPrimario(
                  texto: 'Cerrar de todos modos',
                  onPressed: () => Navigator.pop(ctx, 1),
                  expandido: false,
                ),
              ],
            ),
          );
          if (decision == null || decision == 2) return; // cancelar
          if (decision == 0) continue; // reintentar: otra vuelta real
          accion = 1;
        }

        // confirmarCierre() re-calcula el desglose fresco justo antes
        // de encolar (auditoría ChatGPT #8) y usa UUID estable.
        final res = await TurnoService.instance.confirmarCierre(
          turnoId: '${prep['turnoId']}',
          forzado: accion == 1 && !limpio,
        );
        if (!mounted) return;
        final estado = '${res['estado'] ?? ''}';
        final conInc = res['tiene_incidencias'] == 1;
        mostrarSnack(context, estado == 'cerrado_sincronizado'
                ? (conInc
                    ? 'Turno cerrado ✓ con incidencias ⚠️'
                    : 'Turno cerrado ✓')
                : 'Turno cerrado ⏳ (pendiente de sincronizar)'
                    '${conInc ? ' con incidencias ⚠️' : ''}', significado: SignificadoChip.exito);
        await _cargar(forceRefresh: true);
        return; // fin del flujo
      }
    } catch (e) {
      cerrarDialogoSync();
      if (mounted) {
        AppLog.error('home', 'cerrar_turno_fallo', d: '$e');
        mostrarSnack(context, 'Error al cerrar el turno: ${mensajeErrorAmable(e)}', significado: SignificadoChip.error);
      }
    } finally {
      cerrarDialogoSync();
      if (mounted) setState(() => _procesandoTurno = false);
    }
  }

  /// Dato financiero simple (no tocable).
  Widget _datoFinanciero(String titulo, String valor, Color color,
      {String? detalle}) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(valor,
            style: AppTexto.displayPequeno
                .copyWith(color: color)),
        Text(titulo, style: AppTexto.secundario),
        if (detalle != null)
          Text(detalle,
              style: AppTexto.metadato.copyWith(
                  color: AppColores.textoSecundario(context))),
      ],
    );
  }

  /// Dato financiero tocable (navega al detalle). Rediseño
  /// Argón: cada celda lleva superficie sutil + micro-chevron
  /// para que se vea que es un botón independiente (antes
  /// parecían texto estático).
  Widget _datoFinancieroTappable(String titulo, String valor,
      Color color, VoidCallback onTap,
      {String? detalle, Color? fondo}) {
    return InkWell(
      // 1.39 (GC-15): el radio de la onda = el de la
      // decoración (sm); con md la onda desbordaba 4 dp
      // por las esquinas al tocar.
      borderRadius:
          BorderRadius.circular(AppRadio.sm),
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.all(AppEspacio.sm),
        decoration: BoxDecoration(
          // 1.38 (restauración del diseño): la celda
          // tocable vuelve a su superficie de la 1.36
          // (fondo de scaffold translúcido, radio sm) —
          // la 1.37 (HOME-D11) la había igualado a la
          // superficie elevada y envuelto las celdas no
          // tocables en _celdaFinanciera.
          // 1.39: [fondo] permite el tinte propio de la
          // celda (el ámbar suave de «A entregar» en la
          // rejilla de «Mi Turno Hoy»).
          color: fondo ??
              Theme.of(context)
                  .scaffoldBackgroundColor
                  .withValues(alpha: 0.5),
          borderRadius: BorderRadius.circular(AppRadio.sm),
        ),
        child: Stack(
          children: [
            Padding(
              padding: const EdgeInsets.only(right: AppEspacio.lg),
              child: _datoFinanciero(titulo, valor, color,
                  detalle: detalle),
            ),
            const Positioned(
              top: 0,
              right: 0,
              child: Icon(Icons.arrow_outward_rounded,
                  size: 12, color: Colors.grey),
            ),
          ],
        ),
      ),
    );
  }

  /// (La gráfica de los últimos 7 días que vivía aquí
  /// — _semanaDueno, 1.35 M-1/M-8 — se retiró de la
  /// principal en la 1.38 por decisión expresa de Jc
  /// (2026-11-20): «la gráfica esa de 7 días quitarla».
  /// La utilidad pura textoDiferenciaHoyAyer se
  /// conserva al final del archivo, con sus tests.)

  /// v1.13.0 (Bloque 4): los datos de las filas de
  /// «Atención hoy» — una por alerta, solo las de
  /// contador > 0. Cada fila navega a su destino.
  /// Campo 1.35 (2026-11-17): extraídos de _tiraAlertas
  /// — las filas las comparten la tarjeta «Atención
  /// hoy» del entrenador y la Zona 2 del dueño.
  List<({IconData icono, String texto, int conteo, Color color, VoidCallback ir})>
      _datosFilasAtencion() {
    final filas = <({IconData icono, String texto, int conteo, Color color, VoidCallback ir})>[];
    // 1.35 (corrección E3, C6-01): la fila «Esperando
    // atención» SALE de la tira: agregaba las solicitudes
    // de inscripción y los reportes Plus que «Por Decidir»
    // ya anuncia fila a fila en la misma portada — el
    // mismo pendiente dos veces. La señal `_atencion` se
    // queda: alimenta la insignia de urgencias de la barra
    // (urgenciasHome), que es la voz única a nivel cáscara.
    if (_vencen > 0) {
      filas.add((icono: Icons.event_available_rounded,
          texto: 'Vencen hoy', conteo: _vencen,
          // 1.25 T116 (F1-10): mismo color que la pestaña
          // «Hoy» de Listas (ámbar; el rojo es de Atrasados).
          color: AppColores.alerta,
          ir: () => MarcoNav.irAClientes(const DestinoClientes(
              segmento: 'vencimientos', tabListas: 0))));
    }
    if (_atras > 0) {
      // 1.25 T116 (F1-10): destino y color por la MISMA
      // urgencia que usa el módulo de Vencimientos — antes
      // la tira abría siempre «-30d» aunque todo fuera +30d.
      // 1.39 (Hydrogen H-06, adjudicado): la cifra ya NO
      // anuncia el total (leves +30d) aterrizando en UNA
      // pestaña: con ambos grupos presentes, la primera
      // vista escondía parte de lo contado. El segmento se
      // parte por urgencia — un segmento por grupo, con su
      // conteo y su pestaña (el mismo vocabulario de las
      // pestañas de Listas); cada grupo en cero no pinta
      // segmento (regla de cero de la casa). El oráculo
      // urgenciaVencimientos sigue mandando en el color de
      // cada grupo y en el Dashboard, que no se toca.
      final leves = _atras - _atras30;
      if (leves > 0) {
        final urg = urgenciaVencimientos(
            atrasLeve: leves, atras30: 0);
        filas.add((icono: Icons.schedule_rounded,
            texto: 'Atrasados -30d', conteo: leves, color: urg.color,
            ir: () => MarcoNav.irAClientes(DestinoClientes(
                segmento: 'vencimientos',
                tabListas: urg.tabInicial))));
      }
      if (_atras30 > 0) {
        final urg = urgenciaVencimientos(
            atrasLeve: 0, atras30: _atras30);
        filas.add((icono: Icons.schedule_rounded,
            texto: 'Atrasados +30d', conteo: _atras30, color: urg.color,
            ir: () => MarcoNav.irAClientes(DestinoClientes(
                segmento: 'vencimientos',
                tabListas: urg.tabInicial))));
      }
    }
    if (_cumpleHoy > 0) {
      filas.add((icono: Icons.cake_rounded,
          texto: 'Cumpleaños', conteo: _cumpleHoy, color: AppColores.info,
          ir: () => _ir(const CumpleanosScreen())));
    }
    // E3 (C6-01): la fila «Incidencias» también sale: es
    // una fila de «Por Decidir» con el mismo conteo y el
    // mismo destino. El conteo sigue alimentando Por
    // Decidir y la insignia de urgencias de la barra.
    return filas;
  }


  /// 1.35 (M-8): la fila de la Bandeja de WhatsApp del
  /// dueño — solo con avisos pendientes y solo si su
  /// bloque sigue activo en la personalización (con 0
  /// no aparece: regla de Jc). Quien la usa decide la
  /// doble condición; aquí solo se pinta la fila.
  Widget _filaBandejaWhatsapp() {
    return InkWell(
      key: const ValueKey('hoy-bandeja'),
      borderRadius: BorderRadius.circular(AppRadio.sm),
      onTap: () => _ir(const BandejaWhatsappScreen()),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: AppEspacio.md),
        child: Row(
          children: [
            const Icon(Icons.mark_chat_unread_rounded,
                size: 20, color: AppColores.exito),
            const SizedBox(width: 8),
            const Expanded(
              child: Text('Bandeja WhatsApp · Avisos de hoy',
                  style: AppTexto.cuerpo),
            ),
            Text('$_avisosPendientes', style: AppTexto.tituloPagina),
          ],
        ),
      ),
    );
  }


  /// 1.39 (principal nueva, híbrido — pieza de la
  /// Propuesta 2 de Gemini): la TIRA SEGMENTADA de
  /// alertas de clientes — UNA sola superficie dividida
  /// por filetes verticales, un segmento por alerta con
  /// su cifra en el color de texto de su rol y su
  /// rótulo debajo. Sustituye a las filas de atención
  /// apiladas (la rejilla 2×2 de la Propuesta 1 quedó
  /// rechazada): las alertas se leen de un vistazo y la
  /// zona deja de crecer una fila por alerta. Cada
  /// segmento conserva el destino de su fila.
  Widget _tiraSegmentadaAlertas(
      List<
              ({
                IconData icono,
                String texto,
                int conteo,
                Color color,
                VoidCallback ir
              })>
          filas) {
    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (var i = 0; i < filas.length; i++) ...[
            if (i > 0)
              Container(width: 1, color: AppColores.borde(context)),
            Expanded(child: _segmentoAlerta(filas[i])),
          ],
        ],
      ),
    );
  }

  Widget _segmentoAlerta(
      ({
        IconData icono,
        String texto,
        int conteo,
        Color color,
        VoidCallback ir
      })
          f) {
    // La cifra va en el token de TEXTO de su rol (el
    // color crudo de la fila es para iconos/superficies;
    // el de Atrasados ya llega como color de urgencia,
    // pensado para texto).
    final colorCifra = f.color == AppColores.alerta
        ? AppColores.alertaTexto(context)
        : f.color == AppColores.info
            ? AppColores.infoTexto(context)
            : f.color;
    return InkWell(
      onTap: f.ir,
      child: Padding(
        padding: const EdgeInsets.symmetric(
            horizontal: AppEspacio.xs, vertical: AppEspacio.sm),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Text('${f.conteo}',
                style: AppTexto.displayPequeno.copyWith(
                    fontWeight: FontWeight.w800, color: colorCifra)),
            Text(f.texto,
                style: AppTexto.metadato,
                textAlign: TextAlign.center,
                maxLines: 2),
          ],
        ),
      ),
    );
  }

  /// v1.13.0 (Bloque 4): «Atención hoy» del ENTRENADOR —
  /// una sola tarjeta con sus alertas. 1.39: las filas
  /// apiladas pasan a la tira segmentada (la misma pieza
  /// que la Zona 2 del dueño). (La ruta esDueno de esta
  /// tira quedó sin llamadores en la 1.35: la Zona 2 del
  /// dueño es _zonaAccion; el parámetro se conserva por
  /// compatibilidad de la pieza.)
  Widget _tiraAlertas({bool esDueno = false}) {
    final filas = _datosFilasAtencion();
    final hayWhats = esDueno &&
        _bloquesHoy.contains('bandeja') &&
        _avisosPendientes > 0;
    final hayAvisoTurnos =
        esDueno && _turnosSinReporteVisibles.isNotEmpty;
    if (filas.isEmpty && !hayWhats && !esDueno) {
      return const SizedBox.shrink();
    }
    return Padding(
      padding: const EdgeInsets.fromLTRB(
          AppEspacio.lg, AppEspacio.md, AppEspacio.lg, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (filas.isNotEmpty || hayWhats)
            Tarjeta(
              padding: EdgeInsets.zero,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Padding(
                    padding: EdgeInsets.fromLTRB(AppEspacio.lg,
                        AppEspacio.md, AppEspacio.lg, 0),
                    child:
                        Text('Atención hoy', style: AppTexto.titulo),
                  ),
                  if (filas.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.symmetric(
                          horizontal: AppEspacio.lg),
                      child: _tiraSegmentadaAlertas(filas),
                    ),
                  if (hayWhats) ...[
                    if (filas.isNotEmpty) const Divider(height: 1),
                    Padding(
                      padding: const EdgeInsets.symmetric(
                          horizontal: AppEspacio.lg),
                      child: _filaBandejaWhatsapp(),
                    ),
                  ],
                  const SizedBox(height: AppEspacio.xs),
                ],
              ),
            ),
          if (hayAvisoTurnos) ...[
            const SizedBox(height: AppEspacio.md),
            _avisoTurnosSinReporte(),
          ],
        ],
      ),
    );
  }

  /// 1.39: ¿el día del dueño está en CERO? Sin dinero,
  /// sin Buzón, sin mes y sin turnos por reportar (la
  /// bandeja, las alertas y la fila de WhatsApp se
  /// comprueban en _zonaAccion, que es quien las
  /// conoce). NO se excluye la carga inicial: como
  /// todas las zonas de esta portada (que pintan su
  /// forma vacía mientras _cargar aterriza, patrón de
  /// la casa desde la 1.35), la tarjeta sobria es la
  /// forma en cero de la Zona 2; cuando los datos
  /// aterrizan, la composición real la sustituye en el
  /// mismo setState. (Sin esto, además, el arnés de la
  /// Home ensamblada — donde _cargar no aterriza bajo
  /// FakeAsync — no puede ejercitar el estado cero.)
  bool get _esDiaCeroDueno =>
      // 1.39 (Argón M1-03d): el día en cero exige haber
      // LEÍDO — la última carga no pudo haber fallado y el
      // buzón tiene que estar verificado (antes bastaba su
      // `hay` en falso, que un arranque en frío con las
      // cuatro lecturas del buzón fallidas también cumple:
      // «Mostrador al día» sin haber verificado nada).
      // 1.39 (Hydrogen H-10, adjudicado): verificado ya no
      // basta — con 1 éxito de 4 en el primer pase, las
      // otras tres fuentes jamás se leyeron y su cero no
      // es verificado: el «al día» exige las CUATRO
      // fuentes leídas al menos una vez (todoLeido).
      !_falloCarga &&
      _zonaDineroVacia &&
      _buzon.todoLeido &&
      !_buzon.hay &&
      _pagaronMes == 0 &&
      !_pagaronMesSinLeer &&
      _pagoEntrenadoresNeto <= 0 &&
      !_pagoEntrenadoresNetoSinLeer &&
      _turnosSinReporteVisibles.isEmpty;

  /// 1.39 (Argón M1-08): ¿la Zona 2 pinta algo visible?
  /// E3-G (G-A): espejo de la decisión de _bloqueAccion
  /// (bandeja con contenido, Buzón con algo verificado,
  /// día en cero, filas de atención, fila de WhatsApp o
  /// aviso de turnos sin reporte) para que su slot solo
  /// reserve el aire superior cuando el bloque existe
  /// de verdad.
  bool get _hayAlgoEnBloqueAccion {
    if (_bandejaTiene || _turnosSinReporteVisibles.isNotEmpty) {
      return true;
    }
    if (_buzon.verificado && _buzon.hay) return true;
    // 1.39 (H-04): con todos los bloques ocultos el día
    // en cero ya no pinta su línea, así que tampoco
    // reserva aire.
    if (_esDiaCeroDueno && _bloquesHoy.isNotEmpty) return true;
    if (!_bloquesHoy.contains('alertas')) return false;
    return _datosFilasAtencion().isNotEmpty ||
        (_bloquesHoy.contains('bandeja') && _avisosPendientes > 0);
  }

  /// E3-G (G-A): el rótulo de zona DENTRO del bloque
  /// Acción fundido — cuando la superficie trae las
  /// dos zonas (la mano y el Buzón), la de la mano se
  /// nombra en voz baja para que no se lean mezcladas
  /// (la del Buzón conserva su fila de identidad con
  /// icono y pastilla, como en su tarjeta de la 1.39).
  Widget _rotuloZonaAccion(String texto) {
    return Padding(
      padding: const EdgeInsets.only(bottom: AppEspacio.sm),
      child: Text(
        texto.toUpperCase(),
        style: AppTexto.metadato.copyWith(
          fontWeight: FontWeight.w700,
          letterSpacing: 1.1,
          color: AppColores.textoSecundario(context),
        ),
      ),
    );
  }

  /// E3-G (dirección G-A «Primero la mano, después el
  /// dinero», aprobada por Jc el 2026-11-26): el BLOQUE
  /// ACCIÓN del dueño — Buzón y «Por Decidir» fundidos
  /// en UNA superficie con identidad propia (filete
  /// naranja de 3 dp y cabecera «Te espera» con el
  /// conteo total) que ABRE la pantalla. Dentro, dos
  /// zonas rotuladas y NO mezcladas: primero las filas
  /// que exigen la mano (la bandeja de hoy; la tira de
  /// alertas y la fila de WhatsApp como filas del
  /// bloque, no tarjeta propia) y debajo la rejilla
  /// del Buzón (Adelantos y Pomos viven solo en su
  /// zona, como mandó Jc en la 1.39). El conteo de la
  /// cabecera suma lo que espera la mano: decisiones
  /// verificadas de la bandeja (su total reportado) +
  /// partes del Buzón + avisos de WhatsApp pendientes;
  /// si el bloque existe solo por líneas de error o
  /// por la tira, la cabecera no inventa un conteo.
  /// En cero el bloque NO existe (G-A: ni tarjeta «al
  /// día» — una línea de texto basta). La bandeja vive
  /// montada aunque el bloque no exista (con su
  /// GlobalKey conserva el estado al reparentarse): es
  /// quien carga su foto y reporta cuándo aparece algo
  /// y su total. El aviso de turnos sin reporte queda
  /// DEBAJO del bloque, como fila suelta, solo si
  /// existe (G-A §4). Mapeo de la personalización: las
  /// alertas las gobierna el bloque 'alertas' y la
  /// fila de WhatsApp además el 'bandeja', como hasta
  /// hoy; la bandeja y el Buzón no los gobierna
  /// ningún bloque, como hasta hoy.
  Widget _bloqueAccion() {
    final muestraAlertas = _bloquesHoy.contains('alertas');
    final filas = muestraAlertas
        ? _datosFilasAtencion()
        : <
            ({
              IconData icono,
              String texto,
              int conteo,
              Color color,
              VoidCallback ir
            })>[];
    final hayWhats = muestraAlertas &&
        _bloquesHoy.contains('bandeja') &&
        _avisosPendientes > 0;
    final bandeja = BandejaPorDecidir(
      key: _clavePorDecidir,
      incidencias: _incidenciasAbiertas,
      onIr: _ir,
      embebida: true,
      // 1.39 (Argón M1-02): el canal de recarga — el tick
      // sube al final de cada carga buena de Home y la
      // bandeja relee; una liquidación hecha desde la
      // bandeja dispara la recarga de Home en el acto.
      refrescoTick: _tickPorDecidir,
      alMutarArqueo: () => _cargar(forceRefresh: true),
      // 1.39 (Argón M1-03b): la cifra de incidencias es
      // la última buena si la lectura falló: la bandeja
      // lo dice con su línea de error local.
      incidenciasSinVerificar: _incidenciasSinVerificar,
      alCambiarContenido: (v) {
        if (mounted && v != _bandejaTiene) {
          setState(() => _bandejaTiene = v);
        }
      },
      // E3-G: el total de la bandeja alimenta la
      // cabecera «N cosas te esperan» del bloque.
      alCambiarConteo: (n) {
        if (mounted && n != _bandejaConteo) {
          setState(() => _bandejaConteo = n);
        }
      },
    );
    final hayBuzon = _buzon.verificado && _buzon.hay;
    final hayMano = _bandejaTiene || filas.isNotEmpty || hayWhats;
    final hayBloque = hayMano || hayBuzon;
    final totalEspera = _bandejaConteo +
        (hayBuzon ? _buzon.total : 0) +
        (hayWhats ? _avisosPendientes : 0);
    // 1.39 (Hydrogen H-04, adjudicado): con TODOS los
    // bloques ocultos, la línea «al día» no se pinta —
    // la vista pinta en su lugar el texto de vacío de
    // la estación («Ocultaste todos los bloques…») y
    // ambos textos a la vez se contradecían (uno dice
    // que el día está en cero; el otro, que no se ve
    // nada por elección).
    final diaCero =
        _esDiaCeroDueno && !hayBloque && _bloquesHoy.isNotEmpty;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (diaCero) ...[
          // G-A: en cero no hay tarjeta «al día» — una
          // línea de texto basta.
          Padding(
            key: const ValueKey('home-dia-cero'),
            padding: const EdgeInsets.symmetric(
                vertical: AppEspacio.sm),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(Icons.check_circle_rounded,
                    size: 18,
                    color: AppColores.exitoTexto(context)),
                const SizedBox(width: AppEspacio.sm),
                const Text('Mostrador al día',
                    style: AppTexto.subtitulo),
              ],
            ),
          ),
          // La bandeja, montada e invisible (en cero no
          // pinta nada): conserva su foto y su estado.
          bandeja,
        ] else if (hayBloque) ...[
          Tarjeta(
            padding: EdgeInsets.zero,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(AppRadio.lg),
              child: Stack(
                children: [
                  Positioned(
                    left: 0,
                    top: 0,
                    bottom: 0,
                    child: Container(
                        width: 3, color: AppColores.naranja),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(
                        AppEspacio.lg, AppEspacio.md,
                        AppEspacio.lg, AppEspacio.md),
                    child: Column(
                      crossAxisAlignment:
                          CrossAxisAlignment.start,
                      children: [
                        Text('TE ESPERA',
                            style: AppTexto.metadato.copyWith(
                              fontWeight: FontWeight.w700,
                              letterSpacing: 1.1,
                              color: AppColores.naranja,
                            )),
                        if (totalEspera > 0)
                          Text(
                            totalEspera == 1
                                ? '1 cosa te espera'
                                : '$totalEspera cosas te esperan',
                            style: AppTexto.titulo.copyWith(
                                fontWeight: FontWeight.w800),
                          ),
                        // --- Zona de la mano ---
                        if (hayMano) ...[
                          const SizedBox(
                              height: AppEspacio.md),
                          if (hayBuzon)
                            _rotuloZonaAccion('Por decidir'),
                          bandeja,
                          if (filas.isNotEmpty || hayWhats) ...[
                            if (_bandejaTiene)
                              const SizedBox(
                                  height: AppEspacio.md),
                            if (filas.isNotEmpty)
                              _tiraSegmentadaAlertas(filas),
                            if (filas.isNotEmpty && hayWhats)
                              const Divider(height: 1),
                            if (hayWhats) _filaBandejaWhatsapp(),
                          ],
                        ] else
                          bandeja,
                        // --- Zona del Buzón ---
                        if (hayBuzon) ...[
                          if (hayMano) ...[
                            const SizedBox(
                                height: AppEspacio.md),
                            const Divider(height: 1),
                            const SizedBox(
                                height: AppEspacio.md),
                          ] else
                            const SizedBox(
                                height: AppEspacio.md),
                          Row(
                            children: [
                              const Icon(
                                  Icons.markunread_mailbox_rounded,
                                  color: AppColores.naranja,
                                  size: 20),
                              const SizedBox(width: 8),
                              const Expanded(
                                child: Text('Buzón',
                                    style: AppTexto.subtitulo),
                              ),
                              // V6: cantidad → ContadorBadge,
                              // nunca chip de estado.
                              ContadorBadge(numero: _buzon.total),
                            ],
                          ),
                          const SizedBox(height: AppEspacio.sm),
                          _rejillaBuzon(),
                        ],
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ] else
          bandeja,
        if (_turnosSinReporteVisibles.isNotEmpty) ...[
          const SizedBox(height: AppEspacio.md),
          _avisoTurnosSinReporte(),
        ],
      ],
    );
  }



  




}

/// La vista del Mostrador del DUEÑO (1.30 D2 la ordenó;
/// la 1.32 la reordena con el veredicto g132; la 1.33 la
/// reordena por orden de Jc en campo y jubila la zona
/// del mostrador rápido con su barra de buscar). Recibe
/// las secciones ya construidas y solo las ordena.
/// Campo 1.35 (2026-11-17): la composición aprobada
/// por Jc — el orden ES la clave: Zona 1 «El dinero de
/// hoy» → buzón si hay → Zona 2 «Requiere tu acción»
/// (Por Decidir y Atención hoy en una sola tarjeta) →
/// Zona 3 «Tu semana y tu mes», abierta. Nada
/// informativo entierra lo que exige la mano, y nada
/// urgente queda bajo el pulso. (Sustituye al orden de
/// la 1.35 M-8: titular grafito → Por Decidir → buzón
/// → Atención hoy → informe plegado.) La tarjeta de
/// Administración de la 1.30 se jubiló: sus contadores
/// viven en Por Decidir y sus destinos en el Pilar
/// Negocio. Las secciones entran en cascada
/// (fundación de D1) con sus ValueKey estables.
class _VistaHoyDueno extends StatelessWidget {
  final Set<String> bloquesHoy;
  // Yunque 1.36 (C4-02): null cuando la Zona 1 no tiene
  // contenido (doble cero): la sección no existe, como
  // la del entrenador desde 136-1082.
  final Widget? finanzas;
  // E3-G (G-A): el Buzón ya no es un slot propio — es
  // la zona baja del bloque Acción fundido ([accion]).
  final Widget accion;
  // 1.39 (Argón M1-08): la Zona 2 pinta algo visible; si
  // no, su slot no reserva el aire superior (la bandeja
  // sigue montada e invisible dentro: es quien reporta
  // cuando aparece algo).
  final bool accionVisible;
  // 1.39: el Par Operativo (Turnos de hoy | Datos para
  // transferir), siempre visible entre la acción y el
  // mes. No lo gobierna ningún bloque: es puerta
  // permanente, como el cierre.
  final Widget parOperativo;
  // DES-PR-05: null cuando el mes va en cero (ambas
  // celdas) — la Zona 3 no existe, como la Zona 1.
  final Widget? informe;
  final VoidCallback onPersonalizar;
  // 1.39 (Hydrogen H-04, adjudicado): ¿la bandeja «Por
  // Decidir» tiene contenido? El texto de vacío de la
  // estación solo puede afirmar «sigue visible arriba»
  // si de verdad está pintada; sin contenido, la bandeja
  // va montada e invisible y lo honesto es «sigue
  // activa».
  final bool porDecidirTiene;

  const _VistaHoyDueno({
    required this.bloquesHoy,
    required this.finanzas,
    required this.accion,
    required this.accionVisible,
    required this.parOperativo,
    required this.informe,
    required this.onPersonalizar,
    required this.porDecidirTiene,
  });

  List<Widget> secciones() {
    return [
      // E3-G (G-A): el bloque ACCIÓN abre la pantalla —
      // lo que exige la mano va primero, con su forma
      // de «pendiente» (superficie clara con filete
      // naranja). La bandeja «Por Decidir» y el Buzón
      // viven fundidos dentro (dos zonas rotuladas de
      // la misma tarjeta); los gobiernan por dentro
      // los bloques 'alertas' y 'bandeja' y la
      // existencia de contenido; la bandeja y el Buzón
      // no los gobierna ningún bloque, como hasta hoy.
      KeyedSubtree(
        key: const ValueKey('hoy-accion'),
        child: ItemCascada(
          indice: 0,
          child: Padding(
            // 1.39 (Argón M1-08): sin nada visible en el
            // bloque, el aire superior es 0 — el slot
            // existe (la bandeja vive montada dentro)
            // pero no deja hueco muerto, como sus
            // vecinos en cero.
            padding: EdgeInsets.fromLTRB(AppEspacio.lg,
                accionVisible ? AppEspacio.md : 0,
                AppEspacio.lg, 0),
            child: accion,
          ),
        ),
      ),
      // El dinero va DESPUÉS de la mano (G-A): la Zona
      // 1 de la 1.35–1.39 baja a segunda posición. El
      // bloque 'finanzas' de la personalización la
      // gobierna (y gobierna también la Zona 3, como
      // gobernaba el titular y el informe que
      // sustituyen).
      if (finanzas != null && bloquesHoy.contains('finanzas'))
        KeyedSubtree(
          key: const ValueKey('hoy-finanzas'),
          child: ItemCascada(
            indice: 1,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(
                  AppEspacio.lg, AppEspacio.md, AppEspacio.lg, 0),
              child: finanzas!,
            ),
          ),
        ),
      // 1.39: el Par Operativo, entre la acción y el
      // mes — las dos puertas de trabajo diario del
      // mostrador, siempre a la vista.
      KeyedSubtree(
        key: const ValueKey('hoy-par-operativo'),
        child: ItemCascada(
          indice: 2,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(
                AppEspacio.lg, AppEspacio.md, AppEspacio.lg, 0),
            child: parOperativo,
          ),
        ),
      ),
      // Campo 1.35 (2026-11-17): Zona 3 «Tu mes»
      // (DES-PR-04) — el pulso sube a cerrar las zonas,
      // abierto (antes cerraba la pantalla plegado,
      // M-1). Lo gobierna 'finanzas', como la Zona 1, y
      // DES-PR-05: con el mes en cero no se monta.
      if (informe != null && bloquesHoy.contains('finanzas'))
        KeyedSubtree(
          key: const ValueKey('hoy-informe'),
          child: ItemCascada(
            indice: 3,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(
                  AppEspacio.lg, AppEspacio.md, AppEspacio.lg, 0),
              child: informe!,
            ),
          ),
        ),
      // Panel 19: si la estación quedó vacía por
      // elección, se dice. F02-PB (z06_mostrador-3): en
      // estado vacío queda UN solo acceso a «Personalizar
      // mi día» — el IconButton permanente de la cabecera
      // (mostrador-personalizar); el TextButton duplicado
      // de esta vista se retira.
      if (bloquesHoy.isEmpty)
        KeyedSubtree(
          key: const ValueKey('hoy-vacio'),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(
                AppEspacio.lg, AppEspacio.xxl, AppEspacio.lg, 0),
            child: Center(
              child: Column(
                children: [
                  // 1.36 H-B1 (136-329): el texto del vacío
                  // dice lo que de verdad queda visible —
                  // «Por Decidir» no es un bloque ocultable.
                  // 1.39 (Hydrogen H-04, adjudicado): solo
                  // «sigue visible arriba» si la bandeja
                  // tiene contenido y está pintada; sin
                  // contenido va montada e invisible y lo
                  // que sigue es «activa», no visible.
                  Text(
                      porDecidirTiene
                          ? 'Ocultaste todos los bloques de tu día. '
                              '«Por Decidir» sigue visible arriba.'
                          : 'Ocultaste todos los bloques de tu día. '
                              '«Por Decidir» sigue activa: se '
                              'mostrará en cuanto haya algo que '
                              'decidir.',
                      textAlign: TextAlign.center,
                      style: AppTexto.secundario),
                ],
              ),
            ),
          ),
        ),
      // 1.35 (campo nº 5): el aire inferior baja de 96 a
      // un respiro mínimo — el Dock ya no es un FAB que
      // tape el final; los 96 dp eran espacio muerto.
      const SizedBox(key: ValueKey('hoy-aire'), height: 24),
    ];
  }

  @override
  Widget build(BuildContext context) =>
      Column(children: secciones());
}

/// 1.30 (Oleada D2, UI130-31): la vista de «Hoy» del
/// ENTRENADOR, a su medida: tras el mostrador van
/// primero SUS vencimientos de hoy (la tira de alertas)
/// y después su tarjeta de turno y dinero (su pendiente
/// a entregar vive ahí). Recibe solo las secciones que
/// pinta: ni la bandeja ni el buzón del dueño existen
/// en esta vista, y ningún dato de stock de Servicios
/// entra por sus parámetros — la tarjeta financiera se
/// construye en HomeScreen con lo de siempre.
class _VistaHoyEntrenador extends StatelessWidget {
  final Set<String> bloquesHoy;
  // 1.36 (136-1082): null cuando la tarjeta del
  // entrenador no tiene nada que enseñar (en cero y sin
  // nada que atender): la sección no existe.
  final Widget? finanzas;
  final Widget alertas;
  // 1.39: el Par Operativo (Turnos de hoy | Datos para
  // transferir), siempre visible tras la tarjeta del
  // turno (o tras el estado cero honesto).
  final Widget parOperativo;
  final VoidCallback onPersonalizar;
  // 1.37 (HOME-D12): la puerta a Turnos del estado cero.
  // 1.39: la conserva el Par Operativo (su celda
  // «Turnos de hoy»); el parámetro queda por si la
  // vista vuelve a necesitar la puerta suelta.
  final VoidCallback onTurnosHoy;

  const _VistaHoyEntrenador({
    required this.bloquesHoy,
    required this.finanzas,
    required this.alertas,
    required this.parOperativo,
    required this.onPersonalizar,
    required this.onTurnosHoy,
  });

  List<Widget> secciones() {
    return [
      // Primero lo suyo de hoy: la tira de alertas con
      // sus vencimientos por delante (la propia tira ya
      // ordena por rol al construirse en HomeScreen).
      // (La zona del mostrador rápido con la barra de
      // buscar se jubiló en la 1.33, como en la vista del
      // dueño: las acciones viven en el Dock del marco y
      // la búsqueda en el Pilar Clientes y la lupa.)
      if (bloquesHoy.contains('alertas'))
        KeyedSubtree(
          key: const ValueKey('hoy-alertas'),
          child: ItemCascada(indice: 0, child: alertas),
        ),
      // Su tarjeta de turno y dinero (cobrado hoy, su
      // pendiente a entregar, pagaron el mes, su base).
      // 1.36 (136-1082): con finanzas en null (tarjeta
      // en cero, sin nada que atender) la sección no
      // existe, ni siquiera como hueco.
      if (finanzas != null && bloquesHoy.contains('finanzas'))
        KeyedSubtree(
          key: const ValueKey('hoy-finanzas'),
          child: ItemCascada(
            indice: 1,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(
                  AppEspacio.lg, AppEspacio.md, AppEspacio.lg, 0),
              child: finanzas!,
            ),
          ),
        ),
      // 1.37 (HOME-D12 · E12): estado cero HONESTO del
      // entrenador — con bloques visibles pero todo en
      // cero, Hoy ya no abre en un lienzo vacío: un
      // mensaje mínimo que dice el cero. 1.39: el botón
      // «Turnos de hoy» que vivía dentro de esta tarjeta
      // sale: la puerta vive ahora en el Par Operativo
      // de justo debajo (siempre presente, también con
      // la tarjeta de turno montada) — una sola puerta,
      // no dos al mismo destino.
      if (finanzas == null && bloquesHoy.contains('finanzas'))
        KeyedSubtree(
          key: const ValueKey('hoy-entrenador-cero'),
          child: ItemCascada(
            indice: 2,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(
                  AppEspacio.lg, AppEspacio.md, AppEspacio.lg, 0),
              child: Tarjeta(
                child: Text(
                  'Día en cero por ahora: sin cobros ni '
                  'nada por entregar hoy.',
                  textAlign: TextAlign.center,
                  style: AppTexto.secundario,
                ),
              ),
            ),
          ),
        ),
      // 1.39: el Par Operativo del entrenador, tras su
      // tarjeta (o tras el estado cero).
      KeyedSubtree(
        key: const ValueKey('hoy-par-operativo'),
        child: ItemCascada(
          indice: 3,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(
                AppEspacio.lg, AppEspacio.md, AppEspacio.lg, 0),
            child: parOperativo,
          ),
        ),
      ),
      // Panel 19: estación vacía por elección. F02-PB
      // (z06_mostrador-3): sin TextButton duplicado — el
      // único acceso a «Personalizar mi día» en vacío es
      // el IconButton permanente de la cabecera.
      if (bloquesHoy.isEmpty)
        const KeyedSubtree(
          key: ValueKey('hoy-vacio'),
          child: Padding(
            padding: EdgeInsets.fromLTRB(
                AppEspacio.lg, AppEspacio.xxl, AppEspacio.lg, 0),
            child: Center(
              child: Column(
                children: [
                  Text('Tu día está vacío: ocultaste '
                      'todos los bloques.',
                      textAlign: TextAlign.center,
                      style: AppTexto.secundario),
                ],
              ),
            ),
          ),
        ),
      // 1.35 (campo nº 5): el aire inferior baja de 96 a
      // un respiro mínimo, como en la vista del dueño.
      const SizedBox(key: ValueKey('hoy-aire'), height: 24),
    ];
  }

  @override
  Widget build(BuildContext context) =>
      Column(children: secciones());
}



/// Campo 1.35 (2026-11-17): el pintor del anillo de
/// salud se jubiló con su celda — la Zona 3 enseña el
/// «Pagaron el mes» como cifra grande con su % en el
/// detalle (composición aprobada por Jc). Las funciones
/// puras de fracción/porcentaje se quedan: las usa la
/// zona para el detalle.

/// 1.25 T43: fracción del anillo de salud del mes. Sin
/// activos no hay fracción (0) y sin porcentaje (null): la
/// celda enseña «—» en vez de un 0% inventado.
double fraccionSaludMes(int pagaron, int activos) =>
    activos > 0 ? (pagaron / activos).clamp(0.0, 1.0) : 0.0;

int? porcentajeSaludMes(int pagaron, int activos) => activos > 0
    ? (fraccionSaludMes(pagaron, activos) * 100).round()
    : null;

/// 1.25 T45: texto de la diferencia de hoy contra ayer en
/// la serie de 7 días. Serie corta → sin texto; ayer en
/// cero con hoy positivo → «ayer sin cobros» (sin dividir
/// por cero ni inventar un porcentaje infinito).
String textoDiferenciaHoyAyer(List<Map<String, dynamic>> serie) {
  if (serie.length < 2) return '';
  final hoy = (serie.last['monto'] as num?)?.toDouble() ?? 0;
  final ayer =
      (serie[serie.length - 2]['monto'] as num?)?.toDouble() ?? 0;
  if (ayer > 0) {
    final dif = ((hoy - ayer) / ayer * 100).round();
    return dif >= 0 ? 'hoy +$dif% vs ayer' : 'hoy $dif% vs ayer';
  }
  return hoy > 0 ? 'ayer sin cobros' : '';
}

/// 1.25 T49: color del filete vivo de la cabecera según el
/// estado de vencimientos del día. Prioridad: vencidos de
/// +30 días (rojo) > vencen hoy o atrasados leves (ámbar)
/// > limpio (verde).
Color colorAcentoCabecera({
  required int vencenHoy,
  required int atrasLeve,
  required int atras30,
}) {
  if (atras30 > 0) return AppColores.error;
  if (vencenHoy > 0 || atrasLeve > 0) return AppColores.alerta;
  return AppColores.exito;
}


/// 1.25 Panel 19: editor de la estación diaria — un
/// interruptor por bloque, con su ayuda de una línea
/// (qué se pierde al ocultarlo). Devuelve el conjunto
/// elegido o null si se cancela.
class _DialogoEstacionDiaria extends StatefulWidget {
  final Set<String> visibles;
  const _DialogoEstacionDiaria({required this.visibles});

  @override
  State<_DialogoEstacionDiaria> createState() =>
      _DialogoEstacionDiariaState();
}

class _DialogoEstacionDiariaState
    extends State<_DialogoEstacionDiaria> {
  late Set<String> _sel;

  @override
  void initState() {
    super.initState();
    _sel = {...widget.visibles};
  }

  @override
  Widget build(BuildContext context) {
    // 1.37 (HOME-D13): sobre DialogoApp (que ya trae su
    // propio scroll y ancho máximo: fuera el
    // SingleChildScrollView duplicado).
    return DialogoApp(
      titulo: 'Personalizar mi día',
      contenido: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final b in bloquesEstacionDiaria)
            SwitchListTile(
              title: Text(b.titulo),
              subtitle: Text(b.ayuda),
              value: _sel.contains(b.id),
              onChanged: (v) => setState(() {
                if (v) {
                  _sel.add(b.id);
                } else {
                  _sel.remove(b.id);
                }
              }),
            ),
        ],
      ),
      acciones: [
        TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancelar')),
        TextButton(
            onPressed: () => Navigator.pop(context, _sel),
            child: const Text('Guardar')),
      ],
    );
  }
}



