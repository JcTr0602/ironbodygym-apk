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
import '../invitados.dart';
import '../planes_solicitudes.dart';
import '../plus_reportes.dart';
import '../nomina_calc.dart';
import '../nomina_precalc.dart';
import '../nomina_total.dart';
import '../novedades.dart';
import '../perfil.dart';
import '../permisos_entrenador.dart';
import '../cierre_automatico.dart';
import '../conciliacion.dart';
import '../diagnostico_espejo.dart';
import 'diagnostico_espejo_card.dart';
import 'dialogo_pin.dart';
import 'skeleton.dart';
import 'cierre_sesion.dart';
import '../sync.dart';
import '../theme.dart';
import '../tiempo.dart';
import '../version_app.dart';
import '../version_aviso.dart';
import '../actualizacion_app.dart';
import '../actualizacion_textos.dart';
import 'actualizar_app_screen.dart';
import 'banda_actualizacion.dart';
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
import 'planes_pendientes.dart';
import '../fotos_cola.dart';
import 'auditoria.dart';
import 'foto_elegir.dart';
import 'lupa_universal.dart';
import 'marco.dart';
import 'pilar_clientes.dart';
import 'pilar_negocio.dart';
import 'pilar_tienda.dart';
import 'primitivas.dart';
import 'invitados.dart';
import 'por_decidir.dart';
import 'recogida.dart';
import 'reportes_plus.dart';
import 'tarjeta_invitados_plus.dart';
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
      partes.add(p == 1 ? '1 reporte App Plus' : '$p reportes App Plus');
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
    ayuda: 'La fila de avisos del día en «Te espera» (solo dueño)',
  ),
  (
    id: 'alertas',
    titulo: 'Tira de alertas',
    ayuda: 'Los avisos urgentes dentro de «Te espera», bajo Por Decidir',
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

/// 1.50 (A7a-13): aislamiento por fuente de la carga de la
/// portada. Cada lectura corre envuelta: si lanza, se
/// registra y la ranura llega como null — la carga conserva
/// la última cifra buena de ESA fuente (el patrón de las
/// variantes «Seguro» que devuelven null) en vez de abortar
/// la portada entera con `_falloCarga`. El camino feliz no
/// cambia: con todo leído, ningún null aparece.
Future<T?> fuenteAislada<T>(Future<T> fuente, String nombre) async {
  try {
    return await fuente;
  } catch (e) {
    AppLog.error('home', 'fuente_carga_fallo', d: '$nombre: $e');
    return null;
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

  /// 1.48 (F3H-08): la preferencia de estación ya se leyó.
  /// Hasta entonces el Mostrador pinta el esqueleto: la
  /// estación no se monta «con todo visible» para luego
  /// reconfigurarse ante los ojos.
  bool _estacionLeida = false;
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
  // 1.42 (INV-INICIO-G142): la foto de la tarjeta
  // «Invitados · App Plus» — la compone el MISMO segundo
  // pase que la señal de atención (_cargarAtencionDueno),
  // con la MISMA llamada a pendientes(): una sola fuente
  // por pase para la barra, la tarjeta y el titular de
  // Por Decidir (C2). Null hasta el primer pase: la
  // tarjeta no se pinta antes de saber (ni un cero
  // inventado ni un «todo en orden» sin verificar).
  FotoInvitadosInicio? _fotoInvitados;
  List<ReportePlus>? _reportesPendientesFoto;

  /// 1.42 · PLANES-INICIO: la foto de solicitudes de plan
  /// sin atender del último pase del dueño (null = aún sin
  /// lectura buena: la fila no se pinta y no se afirma un
  /// cero) y si el último pase pudo leerlas.
  List<SolicitudPlanPendiente>? _planesPendientes;
  bool _planesSinVerificar = false;

  /// 1.48 (F3H-01): el diagnóstico del espejo deja de ser
  /// tarjeta propia en el scroll: su veredicto vive como
  /// una entrada más del slot único de salud (la última en
  /// precedencia). Se evalúa en cada carga, sin bloquearla.
  bool _espejoProblema = false;

  Future<void> _evaluarEspejoSlot() async {
    try {
      final d = await evaluarEspejoVacio();
      if (!mounted) return;
      final hay = d != null;
      if (hay != _espejoProblema) {
        setState(() => _espejoProblema = hay);
      }
    } catch (_) {
      // El diagnóstico jamás tumba la principal.
    }
  }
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
      // 1.48 (F3H-07 · F2H-07): UN SOLO gesto de plegado —
      // el mismo cálculo de scroll (umbrales 140/60)
      // gobierna el plegado del nombre de cabecera y el
      // compactado del Dock; mueren los dos mecanismos
      // con umbrales y deltas distintos. El icono de
      // sync queda fuera del plegado, como siempre.
      // 1.51 (punto n.º 40, reabierto por Jc): el gesto
      // y sus umbrales NO cambian — lo que cambia es el
      // compacto mismo, que ya no deja solo «Cobrar»:
      // el Dock compacto conserva TODAS sus acciones a
      // un toque (ver DockMostrador en marco.dart). El
      // gesto compartido se conserva a propósito: el
      // daño de campo era la eliminación de acciones,
      // no el umbral, y con el repertorio completo el
      // plegado simultáneo de la cabecera ya no esconde
      // ninguna función.
      if (p > 140 && !_cabeceraPlegada) {
        setState(() {
          _cabeceraPlegada = true;
          _dockCompacto = true;
        });
      } else if (p < 60 && _cabeceraPlegada) {
        setState(() {
          _cabeceraPlegada = false;
          _dockCompacto = false;
        });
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

  /// 1.48 (F3H-07): el Dock ya no se recoge a nada: se
  /// COMPACTA al bajar. Lo gobierna el gesto único de
  /// _alDesplazar (los mismos umbrales 140/60 que
  /// pliegan el nombre de la cabecera).
  /// 1.51 (punto n.º 40, reabierto por Jc): compacto ya
  /// no significa «solo Cobrar» — el Dock compacto
  /// conserva todas sus acciones a un toque (la forma
  /// vive en DockMostrador, marco.dart).
  bool _dockCompacto = false;

  /// Cambia de nivel guardando el offset del saliente y
  /// restaurando el del entrante tras el frame (condición 1
  /// de Argón: la posición nunca se reinicia por un rebuild).
  void _seleccionarPilar(int i) {
    // 1.50 B8b-06: el RE-TOQUE del pilar activo ya no es
    // un toque muerto — era un callejón (ni subía ni
    // recargaba, y cambiar-y-volver tampoco, porque el
    // IndexedStack conserva el offset). Re-toque = «ve
    // arriba» en el Mostrador (el único pilar con
    // controlador propio) y recarga en los demás pilares.
    // La SELECCIÓN (cambio de pilar, PopScope, saltos de
    // MarcoNav) sigue por el camino de siempre.
    if (i == _pilarActivo) {
      if (i == 0 && _scrollCtrl.hasClients) {
        _scrollCtrl.animateTo(0,
            duration: AppMovimiento.media,
            curve: Curves.easeOutCubic);
      } else if (i != 0) {
        _cargar(forceRefresh: true);
      }
      return;
    }
    setState(() {
      _pilarActivo = i;
      _pilaresVisitados.add(i);
      // 1.35 (M-7): al cambiar de pilar, el Dock vuelve.
      _dockCompacto = false;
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
    // 1.49 (A7a-15): si el aviso lanza, la bandera de
    // diálogo de suspendido NO puede quedar pegada toda
    // la sesión: se libera, se registra y se sale sin
    // diálogo (la secuencia de arranque sigue).
    // 20×20 T3 · S01-01: si el AVISO falla, el diálogo
    // sale IGUAL, sin el bloque de aviso — el hecho de
    // la suspensión no depende de ese cálculo, y salir
    // sin diálogo dejaba al suspendido dentro de la
    // app sin que nadie se lo dijera.
    String? aviso;
    try {
      aviso = await avisoPerdidaAlCerrarSesion();
    } catch (e) {
      AppLog.error('home', 'aviso_perdida_suspendido_fallo', d: '$e');
      aviso = null;
    }
    if (!mounted) {
      _mostrandoDialogoSuspendido = false;
      return;
    }
    // 20×20 T3 · S01-02: el diálogo se ESPERA y la
    // bandera se libera al cerrarse — antes el
    // showDialog no se esperaba y la bandera quedaba
    // pegada para siempre si el cierre de sesión
    // fallaba (la verificación no volvía a ofrecerlo).
    try {
      await showDialog(
      context: context,
      barrierDismissible: false,
      // 1.35 (UI-12, oleada 1): con el diálogo de la casa.
      builder: (ctx) => DialogoApp(
        titulo: suspendido
            ? 'Acceso suspendido'
            : 'Cuenta no habilitada',
        // 1.48 (F2H-01): el aviso de purga va en su propio
        // bloque visual (no pegado al cuerpo en el mismo
        // Text) y el único botón nombra lo que hace:
        // cerrar la sesión, no un neutro «Entendido».
        contenido: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(suspendido
                ? 'Tu acceso fue suspendido por el administrador. '
                    'Contacta a Julio César.'
                : 'Tu cuenta todavía no fue habilitada por el '
                    'administrador. Avisa a Julio César para que la '
                    'active.'),
            if (aviso != null) ...[
              const SizedBox(height: AppEspacio.md),
              Container(
                padding: const EdgeInsets.all(AppEspacio.md),
                decoration: BoxDecoration(
                  color: AppColores.error.withValues(alpha: 0.10),
                  borderRadius: BorderRadius.circular(AppRadio.md),
                ),
                child: Text(aviso),
              ),
            ],
          ],
        ),
        acciones: [
          BotonPeligro(
            texto: 'Cerrar sesión',
            expandido: false,
            onPressed: () async {
              // 20×20 T3 · S01-03: primero se cierra la
              // sesión (con el diálogo como velo) y
              // DESPUÉS se cierra el diálogo — antes el
              // pop iba primero y Home quedaba visible y
              // tocable durante el cierre y la purga.
              // 1.49 (A7a-15): el cierre va esperado y
              // guardado, como en _salir: un fallo no
              // queda como error asíncrono sin rastro.
              try {
                await AuthService().signOut();
              } catch (e) {
                AppLog.error('home', 'signout_suspendido_fallo',
                    d: '$e');
              } finally {
                if (ctx.mounted) Navigator.pop(ctx);
              }
            },
          ),
        ],
      ),
      );
    } finally {
      // S01-02: la bandera se libera al cerrarse el
      // diálogo, salga como salga.
      _mostrandoDialogoSuspendido = false;
    }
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

  /// PORTE 1.43 (P1/P2): la oferta descargable del
  /// GestorSesionActualizacion, refrescada junto al
  /// veredicto VER (tras el pull, en
  /// _evaluarVersionGestion). Null = sin oferta: la
  /// banda y la ventana del VER quedan EXACTAMENTE como
  /// siempre. [_ligeraActualizacion] es el predicado
  /// compartido ya evaluado para esa oferta.
  OfertaActualizacion? _ofertaActualizacion;
  bool _ligeraActualizacion = false;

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
          // 1.50 (A7a-16): la lectura de la preferencia va
          // envuelta — si lanza, el error no escapa del
          // listener y el resto del idle (marcar la sync y
          // recargar) corre igual; sin preferencia leída, el
          // banner no se enciende en este pase.
          var quiere = false;
          try {
            quiere =
                await PerfilService.instance.getAvisoFalloSync();
          } catch (e) {
            AppLog.error('home', 'aviso_fallo_sync_lectura', d: '$e');
          }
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
        // 1.50 (A7a-16): ídem en la rama de error — un
        // lanzamiento de la preferencia no escapa del
        // listener; sin lectura, el banner no se toca.
        var quiere = false;
        try {
          quiere =
              await PerfilService.instance.getAvisoFalloSync();
        } catch (e) {
          AppLog.error('home', 'aviso_fallo_sync_lectura', d: '$e');
        }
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
      // 1.49 (A7a-10): por el sello de la casa
      // (_sellarActividad), no escribiendo la preferencia
      // a mano: un solo sitio pone la marca de actividad.
      _sellarActividad();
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
      Map<String, dynamic>? turnoLocal,
      {Map<String, dynamic>? ajustesPre}) async {
    final ahora = ahoraHabana();
    try {
      final db = LocalDb.instance;
      // 1.49 (A7a-05): la carga comparte su lectura.
      final ajustes = ajustesPre ?? await db.getAjustes();
      final patron = parsePatronTurnos(ajustes['horario_turnos']);
      final excepciones =
          parseExcepcionesTurnos(ajustes['horario_excepciones']);
      final hoyIso = isoFechaTurno(ahora);
      // 1.49 (A7a-02): a la resolución solo le llegan las
      // filas de HOY — aperturasHoyConViva descarta las
      // aperturas de otro día con fechaDiaTurno y un
      // cierre solo casa con la apertura de su mismo día
      // (cierreCorrespondeApertura), así que precortar
      // aquí con el MISMO criterio no cambia el resultado
      // y la línea ya no decodifica el historial entero
      // de aperturas y cierres en cada carga.
      final apMirror = [
        for (final a in await db.allMirror('turnos_apertura'))
          if (fechaDiaTurno(a['fecha_turno']) == hoyIso) a,
      ];
      final cierres = [
        for (final c in await db.allMirror('turnos_cierre'))
          if (fechaDiaTurno(c['fecha']) == hoyIso) c,
      ];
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
  /// 1.49 (A7a-15): un paso de la secuencia de arranque
  /// que lanza NO aborta los pasos restantes: se registra
  /// y la serie continúa (antes la serie iba desnuda y un
  /// lanzamiento dejaba sin presentar todo lo demás).
  Future<void> _pasoArranque(
      String nombre, Future<void> Function() paso) async {
    try {
      await paso();
    } catch (e) {
      AppLog.error('home', 'arranque_paso_fallo', d: '$nombre: $e');
    }
  }

  Future<void> _dialogosDeArranque() async {
    // 20×20 T3 · S01-06: el paso de bloqueo va por la
    // misma red que todos los demás (_pasoArranque):
    // si algo escapara de su guarda propia, la
    // secuencia sigue y el velo cae igual — antes iba
    // desnudo y un fallo suyo dejaba el velo puesto
    // sin reintento.
    await _pasoArranque('bloqueo', _arranqueBloqueo);
    // Revisión terminada (con o sin pantalla de PIN de
    // por medio): el velo del arranque se levanta — lo
    // que sigue ya no es la ventana ciega de H-04.
    if (mounted) setState(() => _veloArranque = false);
    if (!mounted) return;
    // v1.3.9 Sprint 1 (#14): cargar permisos y verificar
    // suspensión.
    await _pasoArranque('permisos', _verificarPermisos);
    if (!mounted || _mostrandoDialogoSuspendido) return;
    // v1.3.9 Sprint 4 (#9): verificar cierres automáticos.
    await _pasoArranque('cierres_auto', _verificarCierresAuto);
    if (!mounted) return;
    await _pasoArranque('curacion', _presentarCuracionPendiente);
    if (!mounted) return;
    // v1.12.0 (F4): avisos del dueño al montar.
    await _pasoArranque('avisos_dueno', _mostrarAvisosDueno);
    if (!mounted) return;
    // Compuerta 5: la foto recuperada del selector.
    await _pasoArranque('foto_recuperada', _ofrecerFotoRecuperada);
    if (!mounted) return;
    // "Lo Nuevo" una vez tras actualizar (punto 46).
    await _pasoArranque(
        'novedades', () => mostrarNovedadesSiHay(context));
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
      // 1.49 (A7a-02): el espejo se lee SIN los ids locales
      // por SUBCONSULTA, no con un placeholder por id: el
      // NOT IN armado en Dart crecía con la cola local y
      // reventaba el límite de variables de SQLite antiguo.
      // Mismo resultado: espejo menos los ids que viven en
      // incidencias_local (la deduplicación de siempre).
      final mirrorRows = await db.query(
        'incidencias_mirror',
        where: 'id NOT IN (SELECT id FROM incidencias_local)',
      );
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
      final ajustesCarga = await _leerDatosTransferencia();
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
      unawaited(
          _evaluarVersionGestion(ajustesPre: ajustesCarga));
      // 1.39 (G-F-06): UNA lectura del padrón activo compartida
      // por los cálculos que la aceptan (vencenHoy, atrasados ×2
      // y el anillo de activos), en vez de releerla ~4 veces por
      // carga. avisosWhatsappHoy NO la recibe: su foto excluye
      // las cuentas de prueba (esClienteDePrueba) y esta no —
      // compartirla cambiaría su semántica; clientesActivos()
      // como futuro tampoco, porque su resultado ES la foto y
      // aquí se deriva de la misma lectura sin releer.
      // 1.50 (A7a-13): la foto compartida también va aislada:
      // si falla, llega null y cada lector lee la suya (el
      // contrato de activosPre nullable de siempre).
      final activosPre =
          await fuenteAislada(clientesActivos(), 'clientesActivos');
      // Lecturas independientes en paralelo (no secuenciales).
      // 1.50 (A7a-13): cada ranura va aislada con
      // _fuenteAislada — un lanzamiento de UNA fuente ya no
      // aborta la portada: su ranura llega null y el consumo
      // conserva la última cifra buena de esa fuente.
      final res = await Future.wait([
        fuenteAislada(vencenHoy(activosPre: activosPre), 'vencenHoy'), // 0
        fuenteAislada(atrasados(masDe30: false, activosPre: activosPre),
            'atrasados'), // 1
        fuenteAislada(atrasados(masDe30: true, activosPre: activosPre),
            'atrasados30'), // 2
        fuenteAislada(
            pendienteEntrega(_auth.telegramId), 'pendienteEntrega'), // 3
        fuenteAislada(
            LocalDb.instance.countPendingOps(), 'countPendingOps'), // 4
        fuenteAislada(SyncEngine.instance.detalle(), 'detalleSync'), // 5
        // 6: hueco retirado en la 1.39 (Hydrogen H-13,
        // adjudicado) — aquí corría actividadNoLeidas() en
        // cada carga y su resultado no se leía en ninguna
        // parte (no existe res[6] fuera de este índice):
        // leía SharedPreferences, getMeta y, para no-dueño,
        // el espejo entero de clientes, para nada. El hueco
        // se conserva para no mover los índices 7-23, como
        // los huecos 11 y 21.
        Future.value(0), // 6
        fuenteAislada(PerfilService.instance.getNombreVisible(),
            'getNombreVisible'), // 7
        fuenteAislada(cobradoHoyPorMetodo(), 'cobradoHoyPorMetodo'), // 8
        fuenteAislada(PerfilService.instance.getRecordatorioSync(),
            'getRecordatorioSync'), // 9
        fuenteAislada(
            PerfilService.instance.getHorasAviso(), 'getHorasAviso'), // 10
        // 11: hueco retirado en la 1.23 — aquí bajaba el feed de
        // actividad por actor para la alerta de «sin actividad
        // +12h», muerta desde la v1.3.3 (la sustituyó turnos sin
        // reporte) pero aún calculada en cada carga (H-05). El
        // hueco se conserva para no mover los índices 12-18.
        Future.value(<String, DateTime>{}), // 11
        fuenteAislada(
            _auth.isOwner
                ? pendienteRecoger(excluirTelegramId: _auth.telegramId)
                : Future.value(0.0),
            'pendienteRecoger'), // 12
        fuenteAislada(
            cumpleanosProximos(dias: 0), 'cumpleanosProximos'), // 13
        _contarIncidenciasAbiertas(), // 14 (ya devuelve null en fallo)
        // v1.3.6 (Argón, diseño): contador del botón de WhatsApp.
        fuenteAislada(
            _auth.isOwner
                ? avisosWhatsappHoy().then((l) => l
                    // 1.25 T116 (F1-08): el contador promete
                    // «avisos de hoy»: fuera los recibos de pagos
                    // ya cobrados, que la lista también trae.
                    .where((a) => a['tipo'] != 'recibo')
                    .length)
                : Future.value(0),
            'avisosWhatsappHoy'), // 15
        // v1.4.0: Estadísticas Rápidas — clientes que pagaron el mes
        // (misma definición que la nómina: NominaCalc) y tarifa vigente.
        // 1.39 (Argón M1-03a): la variante SEGURA — un fallo
        // de lectura llega como null («no leído») y la carga
        // conserva la última cifra buena, en vez del 0 que
        // la variante simple devuelve ante un error
        // (indistinguible del «nadie pagó» real).
        NominaCalc.clientesQuePagaronElMesSeguro(
            hoyHabanaIso().substring(0, 7)), // 16 (variante segura)
        fuenteAislada(PerfilService.instance.getPagoEntrenador(),
            'getPagoEntrenador'), // 17
        // post-1.15: neto a pagar a entrenadores (solo dueño;
        // null si no se pudo calcular: se conserva el anterior).
        _auth.isOwner
            ? totalNetoNominaMes(hoyHabanaIso().substring(0, 7))
            : Future.value(null), // 18 (null ya tolerado: conserva)
        // 1.25 T07: el USD del pendiente según el rol.
        fuenteAislada(
            _auth.isOwner
                ? pendienteRecogerUsd(
                    excluirTelegramId: _auth.telegramId)
                : pendienteEntregaUsd(_auth.telegramId),
            'pendienteUsd'), // 19
        // 1.25 T43: activos para el anillo «pagaron el mes».
        // 1.39 (G-F-06): sale de la foto compartida, sin releer.
        // 1.39 (Argón M1-05): el denominador sale del
        // universo COBRABLE de la foto (sin cuentas de
        // prueba ni Cuentas a la Casa), el mismo del que
        // puede salir el numerador — no el padrón crudo.
        // 1.50 (A7a-13): sin foto compartida (su lectura
        // falló) no hay denominador: la ranura llega null y
        // se conserva el anterior.
        activosPre != null
            ? Future.value(conteoActivosCobrables(activosPre))
            : Future<int?>.value(null), // 20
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
        fuenteAislada(LocalDb.instance.creadaTsOpPendienteMasVieja(),
            'creadaTsOpPendienteMasVieja'), // 23
      ]);
      // Cliente protegido (2026-10-26, Protegido 2 H6): los
      // contadores de la principal no cuentan protegidos para un
      // no-dueño (esVistaProtegida ya es owner-safe: al dueño no
      // le quita nada). Se filtra aquí, en la vista, no en los
      // helpers de negocio, para no dejar al dueño sin alertas.
      // 1.50 (A7a-13): las ranuras aisladas pueden llegar
      // null (esa fuente falló): el consumo conserva la
      // última cifra buena en el setState de abajo.
      final v = (res[0] as List?)
          ?.where((c) => !esVistaProtegida(c as Map<String, dynamic>))
          .toList();
      final a = (res[1] as List?)
          ?.where((c) => !esVistaProtegida(c as Map<String, dynamic>))
          .toList();
      final a30 = (res[2] as List?)
          ?.where((c) => !esVistaProtegida(c as Map<String, dynamic>))
          .toList();
      final p = res[3] as double?;
      final porSubir = res[4] as int?;
      final det = res[5] as dynamic;
      final nombreVisible = res[7] as String?;
      final cobrado = res[8] as Map<String, double>?;
      final quiereAviso = res[9] as bool? ?? false;
      final horasUmbral = res[10] as int?;
      final porRecoger = res[12] as double?;
      // Cliente protegido (2026-10-26, Protegido 2 H6): igual que
      // los vencimientos, los cumpleaños de hoy no cuentan
      // protegidos para un no-dueño.
      // 1.38: tampoco cuentan las cuentas del entorno de
      // prueba (esClienteDePrueba, decisión de Jc 2026-11-20).
      final cumple = (res[13] as List?)
          ?.where((c) =>
              !esVistaProtegida(c as Map<String, dynamic>) &&
              !esClienteDePrueba(c))
          .toList();
      // 1.39 (Argón M1-03b): null = la lectura falló; la
      // carga conserva la última cifra buena y lo marca.
      final incidAbiertas = res[14] as int?;
      // v1.3.3 (Argón): turnos de hoy sin reporte real (solo dueño).
      // Antes el chip usaba _entrenadoresSinSync, que mide inactividad
      // de +24h en el feed, no turnos sin reporte.
      // 1.50 (A7a-13): también aislados — un fallo conserva
      // la foto anterior de turnos sin reporte.
      final turnosSinRep = _auth.isOwner
          ? await fuenteAislada(
                  turnosSinReporte(
                      hoyHabanaIso()), // v1.3.4 (Argón): fecha de negocio en La Habana
                  'turnosSinReporte') ??
              _turnosSinReporte
          : <String>[];
      // v1.6.0: recargar los descartes DURABLES del aviso (persisten
      // entre refrescos y reinicios; la detección no cambia).
      if (_auth.isOwner) {
        try {
          await _cargarDescartesSinReporte(hoyHabanaIso());
        } catch (e) {
          AppLog.error('home', 'descartes_sin_reporte_fallo', d: '$e');
        }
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
      // 1.50 (A7a-13): aislada — un fallo conserva la línea
      // anterior en vez de abortar la portada.
      var lineaContexto = _lineaContexto;
      try {
        lineaContexto = await _computarLineaContexto(turnoAct,
            ajustesPre: ajustesCarga);
      } catch (e) {
        AppLog.error('home', 'linea_contexto_fallo', d: '$e');
      }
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
      // 1.50 (A7a-13): con la fuente caída (null) se
      // conserva el cobrado anterior, no un cero fingido.
      final cobradoHoy = _auth.isOwner
          ? (cobrado != null
              ? (cobrado['efectivo'] ?? 0) +
                  (cobrado['transferencia'] ?? 0)
              : _cobradoHoy)
          : (await fuenteAislada(
                      miTurnoHoy(_auth.telegramId, fecha: fechaCobro),
                      'miTurnoHoy'))
                  ?.$1 ??
              _cobradoHoy;
      // Aviso "llevas +Xh sin subir" (item 10: horas configurables)
      String? aviso;
      // 1.36 H-C1 (136-331): la referencia ya no exige un
      // push previo — sin push manda la op pendiente más
      // vieja (res[23]); los pendientes sin ninguna marca
      // legible siguen sin aviso de horas (no se inventa).
      final refAviso = referenciaAntiguedadPendientes(
          ultimaPush: det?.ultimaPush as DateTime?,
          opMasVieja: res[23] as DateTime?);
      if (quiereAviso &&
          porSubir != null &&
          porSubir > 0 &&
          horasUmbral != null &&
          refAviso != null) {
        // H-05: diferencia entre instantes, en UTC (no el reloj
        // local crudo del teléfono).
        final horas = ahoraUtcReal().difference(refAviso).inHours;
        if (horas >= horasUmbral) {
          aviso = '⏳ Llevas $horas h sin subir cambios';
        }
      }
      if (mounted) {
        setState(() {
          // 1.50 (A7a-13): ranura null = esa fuente falló y
          // se conserva la última cifra buena.
          if (v != null) _vencen = v.length;
          if (a != null && a30 != null) {
            _atras = a.length + a30.length;
            _atras30 = a30.length;
          }
          if (p != null) _pendiente = p;
          if (porRecoger != null) _porRecoger = porRecoger;
          final pendienteUsdLeido = res[19] as double?;
          if (pendienteUsdLeido != null) {
            _pendienteUsd = pendienteUsdLeido;
          }
          if (_auth.isOwner && cobrado != null) {
            _cobradoHoyEf = cobrado['efectivo'] ?? 0;
            _cobradoHoyTr = cobrado['transferencia'] ?? 0;
          }
          _cobradoHoy = cobradoHoy;
          if (cumple != null) _cumpleHoy = cumple.length;
          // 1.39 (Argón M1-03b): lectura fallida = se
          // conserva la última cifra buena y se marca la
          // fuente; jamás se asienta un 0 nacido de un error.
          if (incidAbiertas != null) {
            _incidenciasAbiertas = incidAbiertas;
            _incidenciasSinVerificar = false;
          } else {
            _incidenciasSinVerificar = true;
          }
          final avisosLeidos = res[15] as int?;
          if (avisosLeidos != null) _avisosPendientes = avisosLeidos;
          // 1.39 (Argón M1-03a): ídem con «pagaron el mes»
          // (res[16] Segura): null conserva y marca.
          final pagaronMesLeido = res[16] as int?;
          if (pagaronMesLeido != null) {
            _pagaronMes = pagaronMesLeido;
            _pagaronMesSinLeer = false;
          } else {
            _pagaronMesSinLeer = true;
          }
          final activosMesLeidos = res[20] as int?;
          if (activosMesLeidos != null) _activosMes = activosMesLeidos;
          // res[21] era la serie de los últimos 7 días:
          // su gráfica salió de la principal por
          // decisión de Jc (1.38, 2026-11-20) y su
          // consulta murió con ella (ARGON-138 P1-B1):
          // el hueco del lote trae un valor vacío y su
          // resultado no se guarda ni se pinta.
          final tarifaLeida = res[17] as int?;
          if (tarifaLeida != null) _tarifaMes = tarifaLeida;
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
      // 1.41 (pieza 7): la foto de recogidas del panel
      // «El dinero», en el mismo segundo pase.
      if (_auth.isOwner) unawaited(_cargarRecogidasPanel());
      unawaited(_evaluarEspejoSlot());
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
    // 1.50 (A7a-14 · ADJ-150-09): las cuatro fuentes corren
    // EN PARALELO con Future.wait (antes en serie: hasta
    // 4×12 s de espera). Cada fuente conserva su try/catch
    // propio y degrada sola; el setState sigue siendo único
    // al final, con la foto conjunta de siempre.
    // SL-3 (G01-2): un fallo conserva el último conteo bueno
    // y marca su «sin verificar»; jamás deja el contador en
    // un cero que parezca leído (antes el catch vacío apagaba
    // la señal en silencio y el dueño podía no enterarse
    // nunca).
    var reportes = _atencion.reportesPlus;
    var reportesSinVerificar = _atencion.reportesSinVerificar;
    // 1.42 (INV-INICIO): la lista de pendientes de ESTE pase
    // es la única fuente de reportes de la portada — la
    // señal de la barra y la tarjeta salen de ella (C2).
    List<ReportePlus>? pendientes = _reportesPendientesFoto;
    var pendientesSinVerificar = false;
    Future<void> leerReportes() async {
      try {
        final leidos = await PlusReportesService().pendientes();
        pendientes = leidos;
        reportes = leidos.length;
        reportesSinVerificar = false;
      } catch (_) {
        reportesSinVerificar = true;
        pendientesSinVerificar = true;
      }
    }
    // 1.42 (INV-INICIO): el bloque resumen de la tarjeta,
    // por su propia fuente (C1/C2: degrada solo, sin
    // contaminar los reportes). Sin lectura buena y sin
    // foto previa, la caché offline sostiene SOLO este
    // bloque y solo si trae resumen (la caché no guarda
    // cifra de reportes: ese bloque queda «sin verificar»).
    // YUNQUE 1.42 (B-01): la resolución del bloque vive en
    // la pura resolverResumenPaseInvitados — un pase sin
    // lectura (resumen() devuelve null en fallo, nunca
    // lanza) conserva el previo pero SIN VERIFICAR, tenga
    // o no foto previa; antes el «else if» solo marcaba
    // cuando no había foto y el colapso ND7 podía afirmar
    // un cero no verificado en ese pase.
    InvitadosConteos? resumen;
    var resumenDeFoto = false;
    var resumenSinVerificar = false;
    Future<void> leerResumen() async {
      InvitadosConteos? leido;
      try {
        leido = await InvitadosService().resumen();
      } catch (_) {
        leido = null;
      }
      InvitadosConteos? cacheResumen;
      if (leido == null && _fotoInvitados?.resumen == null) {
        try {
          cacheResumen =
              (await InvitadosService().leerCacheInvitados())?.resumen;
        } catch (_) {}
      }
      final resuelto = resolverResumenPaseInvitados(
        leido: leido,
        previo: _fotoInvitados?.resumen,
        previoDeFoto: _fotoInvitados?.resumenDeFoto ?? false,
        cache: cacheResumen,
      );
      resumen = resuelto.resumen;
      resumenDeFoto = resuelto.deFoto;
      resumenSinVerificar = resuelto.sinVerificar;
    }
    // 1.42 (INV-INICIO · F21): los vencidos de la línea
    // plegada, también por su fuente.
    List<ReportePlus>? vencidos = _fotoInvitados?.vencidos;
    var vencidosSinVerificar = false;
    Future<void> leerVencidos() async {
      try {
        vencidos = await PlusReportesService().vencidos();
      } catch (_) {
        vencidosSinVerificar = true;
      }
    }
    // 1.42 · PLANES-INICIO: las solicitudes de plan sin
    // atender, por su propia fuente (la RPC hermana de la
    // del puente) y con la misma disciplina: un fallo
    // conserva la foto anterior y marca «sin verificar»;
    // jamás un cero fingido (Jc las sufrió invisibles: la
    // señal existe para que no vuelva a pasar).
    var planes = _planesPendientes;
    var planesSinVerificar = _planesSinVerificar;
    Future<void> leerPlanes() async {
      try {
        planes = await PlanesSolicitudesService().pendientes();
        planesSinVerificar = false;
      } catch (_) {
        planesSinVerificar = true;
      }
    }

    // 1.50 (A7a-14 · ADJ-150-09): las cuatro lecturas nacen
    // a la vez y se esperan juntas; ninguna lanza (cada una
    // degrada en su try/catch), así que el Future.wait no
    // aborta el pase.
    await Future.wait([
      leerReportes(),
      leerResumen(),
      leerVencidos(),
      leerPlanes(),
    ]);
    if (!mounted || gen != _atencionGen) return;
    setState(() {
      _planesPendientes = planes;
      _planesSinVerificar = planesSinVerificar;
      _atencion = SenalAtencion(
        reportesPlus: reportes,
        reportesSinVerificar: reportesSinVerificar,
      );
      _reportesPendientesFoto = pendientes;
      _fotoInvitados = FotoInvitadosInicio(
        resumen: resumen,
        resumenDeFoto: resumenDeFoto,
        resumenSinVerificar: resumenSinVerificar,
        pendientes: pendientes,
        pendientesSinVerificar: pendientesSinVerificar,
        vencidos: vencidos,
        vencidosSinVerificar: vencidosSinVerificar,
      );
    });
  }

  /// 1.42 (INV-INICIO): la tarjeta «Invitados · App Plus»
  /// del Mostrador del dueño (3.ª posición, §3). Cada cifra
  /// abre la lista en su filtro (F22: `filtroInicial`, que
  /// existía sin llamadores) y los reportes abren la
  /// bandeja; la navegación va por [_ir], así que al
  /// volver la portada recarga y la tarjeta se refresca
  /// sola (C3).
  Widget _tarjetaInvitadosInicio() {
    return TarjetaInvitadosPlus(
      foto: _fotoInvitados!,
      ahora: ahoraHabana(),
      onAbrirLista: (filtro) =>
          _ir(InvitadosScreen(filtroInicial: filtro)),
      onAbrirReportes: () => _ir(const ReportesPlusScreen()),
      onReintentar: () => unawaited(_cargarAtencionDueno()),
    );
  }

  /// SL-3 (G01-2): el aviso «sin verificar» de la atención
  /// en el Mostrador — solo existe si alguna consulta del
  /// segundo pase falló (con todo leído no ocupa, regla de
  /// Jc). No afirma conteos: dice qué no se pudo consultar.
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
  /// 1.41 (pieza 7): carga la foto de recogidas del
  /// panel «El dinero» con las MISMAS fuentes del
  /// selector de recogida y de «Pendiente a recoger»:
  /// el «en mano por entregar» es el pendiente neto
  /// C1 del selector (pendienteDeltaC1 vía
  /// cargarOpcionesRecogida; el USD, pendienteEntregaUsd)
  /// y el «recogido sin aplicar» es la fórmula visible
  /// de recogida.dart. Solo lectura: ni una fórmula de
  /// dinero se toca. Fail-silent: un fallo conserva la
  /// foto anterior, como el Buzón.
  Future<void> _cargarRecogidasPanel() async {
    final gen = ++_recogidasGen;
    try {
      // 1.49 (A7a-03): las tres lecturas raíz nacen a la
      // vez y se esperan después (antes: opciones →
      // sinCup → sinUsd en serie en cada pase).
      final fOpciones = cargarOpcionesRecogida();
      final fSinCup = recogidoSinAplicarPorEntrenador();
      final fSinUsd =
          recogidoSinAplicarPorEntrenador(moneda: 'USD');
      final opciones = await fOpciones;
      final sinCup = await fSinCup;
      final sinUsd = await fSinUsd;
      // N141-03-01: las claves de los mapas que no están
      // en el roster (entrenador bloqueado o de baja con
      // exceso vivo) también tienen fila — el panel
      // cruzaba solo el roster y ese dinero desaparecía
      // de la foto y del «Total recogido sin aplicar»,
      // aunque Caja lo sigue enseñando.
      final huerfanos = tidsSinAplicarFueraDeRoster(
        enRoster: opciones.map((o) => o.telegramId),
        sinAplicarCup: sinCup,
        sinAplicarUsd: sinUsd,
      );
      final opcionesPanel = [
        ...opciones,
        ...await cargarOpcionesHuerfanasRecogida(huerfanos),
      ];
      // 1.49 (A7a-03): el pendiente USD de cada
      // entrenador se lee en paralelo (antes: un await
      // por entrenador en bucle); el mapa se compone en
      // el orden del panel, con el mismo umbral.
      final usds = await Future.wait([
        for (final o in opcionesPanel)
          pendienteEntregaUsd(o.telegramId),
      ]);
      final pendUsd = <int, double>{};
      for (var i = 0; i < opcionesPanel.length; i++) {
        final u = usds[i];
        if (u > 0.01) pendUsd[opcionesPanel[i].telegramId] = u;
      }
      if (!mounted || gen != _recogidasGen) return;
      setState(() {
        _recogidasFotoAnterior = false;
        _recogidasPanel = filasRecogidasPanel(
          opciones: opcionesPanel,
          pendienteUsdPorTid: pendUsd,
          sinAplicarCup: sinCup,
          sinAplicarUsd: sinUsd,
        );
      });
    } catch (_) {
      // Fail-silent: se conserva la foto anterior — y la
      // franja lo marca dentro de su desplegado (F3H-03).
      // 1.50 (A7a-17): con la misma guarda de generación
      // del try — un catch tardío de un pase superado no
      // marca la foto vigente como anterior.
      if (mounted &&
          gen == _recogidasGen &&
          _recogidasPanel.isNotEmpty) {
        setState(() => _recogidasFotoAnterior = true);
      }
    }
  }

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
    // 1.49 (A7a-11): UNA sola forma de leer una fuente
    // del buzón — la lectura devuelve su conteo o null
    // si falló; cada fuente conserva su conteo anterior
    // en el fallo y marca su leída/sin-verificar con la
    // misma regla (antes: cuatro bloques try/catch casi
    // idénticos con las banderas copiadas a mano).
    Future<int?> leerFuente(Future<int> lectura) async {
      try {
        return await lectura;
      } catch (_) {
        return null;
      }
    }

    // 1.49 (A7a-03): las cuatro lecturas NACEN a la vez
    // y se esperan después — van en paralelo, no en
    // serie; el resultado y las banderas de cada fuente
    // se aplican en el mismo orden y con la misma regla.
    final fReservas = leerFuente(LocalDb.instance
        .contarMirrorPorCampo('reservas', 'estado', 'solicitada'));
    final fAdelantos = leerFuente(LocalDb.instance
        .contarMirrorPorCampo('solicitudes_adelanto', 'estado',
            'pendiente',
            nuloEsValor: true));
    final fRellenos = leerFuente(SolicitudesRellenoService
        .instance
        .pendientesParaDueno()
        .then((l) => l.length));
    final fConciliaciones = leerFuente(
        ConciliacionService.instance.conteoPorComprobar());
    final rReservas = await fReservas;
    if (rReservas != null) {
      // 1.49 (A7a-02): el buzón solo necesita el CONTEO:
      // contarMirrorPorCampo cuenta en SQL sin decodificar
      // el espejo entero (mismo criterio que el where de
      // siempre sobre el mapa crudo).
      reservas = rReservas;
      verificado = true;
      reservasLeida = true;
      reservasSinVerificar = false;
    } else {
      reservasSinVerificar = true;
    }
    final rAdelantos = await fAdelantos;
    if (rAdelantos != null) {
      // 1.49 (A7a-02): ídem adelantos — el conteo sale del
      // espejo sin construir la lista del dueño ni su
      // overlay de resoluciones (el overlay anota la
      // decisión encolada en campos aparte y NUNCA cambia
      // el estado de la solicitud: el 'pendiente' que se
      // cuenta es el del espejo, con la tolerancia de
      // fromMirror — sin estado ⇒ 'pendiente').
      adelantos = rAdelantos;
      verificado = true;
      adelantosLeida = true;
      adelantosSinVerificar = false;
    } else {
      adelantosSinVerificar = true;
    }
    final rRellenos = await fRellenos;
    if (rRellenos != null) {
      rellenos = rRellenos;
      verificado = true;
      rellenosLeida = true;
      rellenosSinVerificar = false;
    } else {
      rellenosSinVerificar = true;
    }
    // 1.30 (Oleada D2, UI130-33): la cuarta fuente — las
    // transferencias por comprobar, con el MISMO conteo
    // espejo que alimenta la fila de urgencia del
    // Dashboard (ConciliacionService.conteoPorComprobar:
    // pendiente + problema según conciliacionAccionable,
    // con el overlay de marcas en cola, así que lo que el
    // dueño marca en su teléfono deja de contar al
    // instante). Con la regla de la casa: un fallo
    // conserva el conteo anterior de ESTA fuente, nunca
    // lo pone a 0.
    final rConciliaciones = await fConciliaciones;
    if (rConciliaciones != null) {
      conciliaciones = rConciliaciones;
      verificado = true;
      conciliacionesLeida = true;
      conciliacionesSinVerificar = false;
    } else {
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
    // F3B-41: la bandeja se ordena POR SEVERIDAD (ver
    // ConteoBuzon.partesPorSeveridad), no por el orden de
    // conteo de las fuentes.
    final partes = _buzon.partesPorSeveridad;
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
                const SizedBox(width: AppEspacio.sm),
                // 1.48 (F3H-05): la celda impar conserva su
                // media rejilla (su hueco queda declarado),
                // no se expande al 100 %.
                Expanded(
                    child: f + 1 < partes.length
                        ? _celdaBuzon(partes[f + 1])
                        : const SizedBox.shrink()),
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
  /// Una celda del Buzón como DATO (F3H-05): conteo a la
  /// izquierda en su cifra, la etiqueta a su lado y el
  /// icono al fondo — sin la gramática de puerta de la
  /// rejilla de Accesos (icono sobre rótulo, centrado).
  /// El toque conserva su destino de siempre.
  Widget _celdaBuzon(ParteBuzon parte) {
    return Material(
      color: AppColores.superficieElevada(context),
      borderRadius: BorderRadius.circular(AppRadio.md),
      child: InkWell(
        borderRadius: BorderRadius.circular(AppRadio.md),
        onTap: () => _abrirBuzon(parte.destino),
        // 1.50 (B10c-03): la celda garantiza 48 dp — a
        // una línea medía ≈44,8, bajo el suelo de la
        // casa que sus hermanas de banda sí declaran
        // (_avisoTurnosSinReporte, _franjaRecogidas).
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 48),
          child: Padding(
            padding: const EdgeInsets.all(AppEspacio.sm),
            child: Row(
            children: [
              Text('${parte.conteo}',
                  style: AppTexto.displayPequeno.copyWith(
                    fontWeight: FontWeight.w800,
                  )),
              const SizedBox(width: AppEspacio.sm),
              Expanded(
                child: Text(parte.etiqueta,
                    style: AppTexto.secundario, maxLines: 2),
              ),
              Icon(_iconoBuzon(parte.destino),
                  size: 18, color: AppColores.naranja),
              ],
            ),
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
          // 1.48 (F2H-01): con purga pendiente la salida
          // es destructiva y pesa como tal (BotonPeligro);
          // sin aviso, el primario de siempre.
          if (aviso == null)
            BotonPrimario(
              texto: 'Salir',
              onPressed: () => Navigator.pop(ctx, true),
              expandido: false,
            )
          else
            BotonPeligro(
              texto: 'Cerrar sesión igualmente',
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

  /// 1.50 B8b-11: guarda de reentrada de _ir — un doble
  /// toque apilaba dos veces la misma ruta (la guarda se
  /// pone SÍNCRONA, antes del push, y se libera al
  /// cerrarse la ruta).
  bool _navegando = false;

  void _ir(Widget w) {
    if (_navegando) return;
    _navegando = true;
    Navigator.of(context)
        .push(RutaIron(builder: (_) => w))
        // Gemini: forzar refresh al volver (bypass caché 30s).
        .then((_) {
      _navegando = false;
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
    // 1.50 (B10c-08): los avisos se presentan en UN solo
    // diálogo — antes era un DialogoApp «Entendido» POR
    // AVISO, en bucle: con tres avisos vigentes, el
    // arranque encadenaba tres ventanas seguidas (el
    // residuo vivo de F2H-02, el techo de un diálogo).
    // La semántica de «visto» por aviso NO cambia: los
    // de una_vez se marcan ANTES de mostrar (si la app
    // muere con el diálogo abierto, no repiten) y los
    // descartables DESPUÉS de cerrarlo, como hasta hoy.
    for (final aviso in avisos) {
      if (aviso.modo == 'una_vez') {
        try {
          await AvisosEntrenadorService.instance.marcarVisto(aviso);
        } catch (_) {}
      }
    }
    // 1.39 (Argón M1-08): tras el await de marcarVisto el
    // State pudo desmontarse: sin esta re-comprobación el
    // showDialog caía sobre un context muerto.
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      // 1.37 (HOME-D13): sobre DialogoApp.
      builder: (ctx) => DialogoApp(
        titulo: avisos.length == 1 ? avisos.single.titulo : 'Avisos',
        contenido: avisos.length == 1
            ? Text(avisos.single.mensaje)
            : Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (var i = 0; i < avisos.length; i++) ...[
                    if (i > 0) const SizedBox(height: AppEspacio.lg),
                    Text(avisos[i].titulo, style: AppTexto.subtitulo),
                    const SizedBox(height: AppEspacio.xs),
                    Text(avisos[i].mensaje, style: AppTexto.cuerpo),
                  ],
                ],
              ),
        acciones: [
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Entendido'),
          ),
        ],
      ),
    );
    for (final aviso in avisos) {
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
            // VER-5 + F3B-26 (1.48): la banda del aviso de
            // versión, fija sobre el pilar principal SOLO
            // si la actualización es obligatoria (política
            // única en banda_actualizacion.dart). La
            // opcional no ocupa la entrada: espera en la
            // fila «Actualización» de Ajustes, con el mismo
            // veredicto y su fecha. Sin veredicto, ni un
            // píxel — cero espacios muertos.
            if (_pilarActivo == 0 &&
                _veredictoVersion != null &&
                bandaActualizacionVisible(
                  requiereAviso: _veredictoVersion!.requiereAviso,
                  veredicto: _veredictoVersion,
                  oferta: _ofertaActualizacion,
                ))
              // PORTE 1.43 (P2): con oferta descargable
              // del gestor, la banda es la delta (texto
              // con el tamaño ligero y «Actualizar» que
              // abre P4); sin oferta, la del VER intacta.
              _ofertaActualizacion != null
                  ? BandaActualizacionGestion(
                      veredicto: _veredictoVersion!,
                      oferta: _ofertaActualizacion,
                      ligeraDisponible: _ligeraActualizacion,
                      alTocarActualizar: _abrirActualizacion,
                    )
                  : _bandaVersionGestion(),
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
            // 1.47 (G147-11): la «Versión visible» salió
            // de este pie — subió a la cabecera, junto a
            // la identidad (corrección de Jc, 2026-12-06;
            // la monta CabeceraMarco en marco.dart).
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
        return PilarNegocio(
            esDueno: esDueno, esSoloLectura: _auth.esSoloLectura);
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
  /// 1.49 (A7a-05): devuelve los ajustes leídos (o null
  /// si la lectura falló) para que la carga los comparta
  /// con el veredicto de versión y la línea de contexto
  /// en vez de releerlos tres veces por carga; llamada
  /// sin compartir (la puerta, la apertura del diálogo)
  /// lee los suyos como siempre.
  Future<Map<String, dynamic>?> _leerDatosTransferencia() async {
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
      return ajPuerta;
    } catch (e) {
      AppLog.error('home', 'cargar_datos_transferencia_fallo',
          d: '$e');
      return null;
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
  // 1.50 (A7a-17): generación de la evaluación de versión —
  // un resultado tardío de una evaluación superada no pisa
  // el veredicto vigente ni dispara sus tareas.
  int _genVersionGestion = 0;

  Future<void> _evaluarVersionGestion(
      {Map<String, dynamic>? ajustesPre}) async {
    final gen = ++_genVersionGestion;
    try {
      // 1.49 (A7a-05): con ajustesPre (la carga) no se
      // relee; sin él (las demás llamadas) se lee como
      // siempre.
      final ajustes =
          ajustesPre ?? await LocalDb.instance.getAjustes();
      final instalada = VersionApp.enCache ?? await VersionApp.leer();
      final v = veredictoVersionGestion(
        instaladaCruda: instalada,
        ajustes: ajustes,
        hoyHabana: ahoraHabana(),
        ahoraReal: DateTime.now().toUtc(),
      );
      // 1.50 (A7a-17): tras los awaits, solo la evaluación
      // vigente (y con la pantalla viva) asienta el
      // veredicto y dispara sus tareas.
      if (!mounted || gen != _genVersionGestion) return;
      final cambio = v?.estado != _veredictoVersion?.estado ||
          v?.versionObjetivo != _veredictoVersion?.versionObjetivo ||
          v?.instalada != _veredictoVersion?.instalada;
      _veredictoVersion = v;
      if (cambio && mounted) setState(() {});
      // PORTE 1.43: la oferta del actualizador se
      // refresca en este mismo punto (tras el pull, con
      // los ajustes ya frescos): es el enganche del
      // GestorSesionActualizacion a la sesión — sin
      // ciclos nuevos.
      unawaited(_refrescarOfertaActualizacion());
      if (v != null && v.requiereAviso && _syncOcurrioSesion) {
        unawaited(_quizasMostrarVentanaVersion(v));
      }
    } catch (e) {
      AppLog.error('home', 'evaluar_version_gestion_fallo', d: '$e');
    }
  }

  /// PORTE 1.43 (P1/P2): refresca la oferta descargable
  /// del gestor de sesión ÚNICO por proceso y el
  /// predicado de la vía ligera para esa oferta.
  /// Defensivo como el veredicto: un fallo conserva lo
  /// anterior y no tumba nada; sin oferta, home queda
  /// exactamente como hoy (la banda/ventana del VER sin
  /// la acción delta).
  Future<void> _refrescarOfertaActualizacion() async {
    try {
      final sesion = await sesionActualizacionVigente();
      final oferta = sesion.oferta;
      // El refresco del controlador reconcilia el
      // estado persistido con la oferta (revocación,
      // instalación observada, limpieza de releases
      // superadas): la banda solo necesita la oferta,
      // pero el estado queda fresco para Ajustes y P4.
      await sesion.controlador.refrescar();
      final ligera = oferta != null
          ? await esLigeraDisponibleAhora(oferta)
          : false;
      if (!mounted) return;
      if (_ofertaActualizacion?.releaseId != oferta?.releaseId ||
          _ligeraActualizacion != ligera) {
        setState(() {
          _ofertaActualizacion = oferta;
          _ligeraActualizacion = ligera;
        });
      } else {
        _ofertaActualizacion = oferta;
        _ligeraActualizacion = ligera;
      }
    } catch (e) {
      AppLog.error('home', 'refrescar_oferta_actualizacion_fallo',
          d: '$e');
    }
  }

  /// Abre la habitación única de la actualización (P4)
  /// con la oferta que el gestor ya conoce.
  void _abrirActualizacion() {
    final oferta = _ofertaActualizacion;
    if (oferta == null) return;
    unawaited(abrirActualizarApp(context,
        oferta: oferta, veredicto: _veredictoVersion));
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
      // PORTE 1.43 (P1): con oferta descargable, la
      // ventana del VER se extiende — el tamaño ligero
      // (con el predicado en true) y el botón que abre
      // P4; sin oferta, la ventana de siempre, idéntica.
      final ofertaVentana = _ofertaActualizacion;
      if (ofertaVentana != null) {
        await mostrarVentanaActualizacionGestion(
          context,
          v,
          ofertaVentana,
          _abrirActualizacion,
          ligera: _ligeraActualizacion,
        );
        return;
      }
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
            BotonPrimario(
              texto: 'Pedir la actualización',
              expandido: false,
              onPressed: () {
                Navigator.of(ctx).pop();
                unawaited(launchUrl(
                  uriWhatsAppVersionGestion(v),
                  mode: LaunchMode.externalApplication,
                ).catchError((_) => false));
              },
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
            child: const Text('Pedir por WhatsApp'),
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
    // 1.50 (A7a-20): candado antes del await de la lectura —
    // un doble toque no apila dos diálogos.
    if (_datosTransferirEnCurso) return;
    _datosTransferirEnCurso = true;
    try {
      // B6: lectura fresca al abrir, no la de la carga.
      // 20×20 T2 · S01-07: si la lectura fresca FALLA
      // (null), la tarjeta no se abre: enseñaría los
      // datos bancarios de la carga anterior — viejos o
      // vacíos — como si fueran los vigentes. Se avisa y
      // no se abre nada.
      final leidos = await _leerDatosTransferencia();
      if (!mounted) return;
      if (leidos == null) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
                'No se pudieron leer los datos bancarios. Revisa de nuevo en un momento.'),
          ),
        );
        return;
      }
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
    } finally {
      _datosTransferirEnCurso = false;
    }
  }

  /// Campo 1.35 (2026-11-17): la frescura cierra la
  /// línea de contexto en su forma corta («act.
  /// 14:43») — dicha UNA sola vez en toda la pantalla
  /// (composición aprobada por Jc); fuera de la tarjeta
  /// del dinero, donde antes se repetía al pie.
  /// Reconciliación 1.36 (marco 200 %): la frescura
  /// también cede espacio — a escala extrema de letra,
  /// ella y el botón solos desbordaban la fila por
  /// 32 px; con Flexible + elipsis la fila aguanta sin
  /// cambiar la composición aprobada a escala normal.
  /// 1.41 (pieza 2): la frescura vive ahora en la
  /// SEGUNDA línea de la franja (con el turno), como
  /// parte de esa línea tranquila.
  /// N141-03-03: junto al turno, la frescura ya NO
  /// compite en el reparto flex — dos Flexible 1:1
  /// topaban el turno a exactamente el 50 % del ancho y
  /// «Turno de Gabriel hasta las 12:00» se truncaba con
  /// espacio libre a su derecha. Ahora ocupa su
  /// intrínseco (con su elipsis) y el turno es el único
  /// hijo flex de la línea. La guarda de escala extrema
  /// de la 1.36 sobrevive solo en la rama sin línea de
  /// contexto, donde la frescura y el botón van solos en
  /// la fila y allí sí la envuelve un Flexible.
  /// [conTurno] manda también su aire: el padding
  /// izquierdo solo existe con turno delante; sin turno,
  /// la frescura abre la línea alineada con la fecha.
  Widget _frescuraContexto({bool conTurno = false}) {
    return Padding(
      padding: EdgeInsets.only(left: conTurno ? AppEspacio.sm : 0),
      child: Text(_textoActCorto(),
          key: const ValueKey('home-act'),
          softWrap: false,
          overflow: TextOverflow.ellipsis,
          style: AppTexto.metadato),
    );
  }

  Widget _cuerpoMostrador(bool esDueno) {
    // 1.41 (pieza 2): la línea de contexto se parte en
    // sus dos voces — la fecha manda en la primera
    // línea y el turno (con la frescura) en la segunda:
    // fuera el «Turno de Gabriel hasta las / act. /
    // 12:00» roto a mitad de frase de la captura.
    final partesContexto = partirLineaContexto(_lineaContexto);
    final items = <Widget>[
      // Yunque 2.34 (B-3): si la base no abrió, eso va
      // PRIMERO — por encima del banner de sync y de los
      // contadores en cero, que sin este aviso mienten.
      // 1.48 (F3H-01): SLOT ÚNICO DE SALUD — los cinco
      // avisos superiores (base, sync, atención, buzón y
      // espejo) dejan de apilarse como tarjetas: queda UNA
      // señal con precedencia pintada y su detalle en
      // ventana. En un día sano, cero píxeles.
      KeyedSubtree(
          key: const ValueKey('home-salud'), child: _slotSalud()),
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
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(partesContexto.fecha,
                            style: AppTexto.secundario),
                        Row(
                          children: [
                            if (partesContexto.turno.isNotEmpty)
                              Flexible(
                                child: Text(partesContexto.turno,
                                    softWrap: false,
                                    overflow:
                                        TextOverflow.ellipsis,
                                    style: AppTexto.metadato),
                              ),
                            // N141-03-03: fuera del reparto
                            // flex — su intrínseco junto al
                            // turno, único hijo flex.
                            // 1.48 (F3H-01 · X-2): si la tira
                            // de salud visible ya es de sync,
                            // la frescura textual cede — la
                            // tira es la única frase de sync
                            // de esta carga.
                            if (!_saludEsSync)
                              _frescuraContexto(
                                  conTurno:
                                      partesContexto.turno.isNotEmpty),
                          ],
                        ),
                      ],
                    ),
                  ),
                )
              else ...[
                const Spacer(),
                // 1.36 (marco 200 %): sin línea de
                // contexto, la frescura y el botón van
                // solos en la fila — aquí el Flexible de
                // la guarda de escala extrema se conserva
                // (N141-03-03 solo la saca del reparto
                // junto al turno).
                if (!_saludEsSync) Flexible(child: _frescuraContexto()),
              ],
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
                // 1.48 (F2H-05): diana real de 48 dp — el
                // suelo táctil de la casa manda sobre la
                // compactación G8 de la 1.38 (la línea de
                // contexto ya mide ~48 con sus dos voces).
                padding: const EdgeInsets.all(AppEspacio.sm),
                constraints: const BoxConstraints(
                    minWidth: 48, minHeight: 48),
                icon: const Icon(Icons.tune_rounded, size: 20),
                onPressed: _personalizarEstacion,
              ),
            ],
          ),
        ),
      ),
      // E3-G (G-A): la puerta «Todas las secciones»
      // deja de vivir DOS veces en la pila (la fila
      // fina fija de DES-PR-06 bajo la línea de
      // contexto y la tarjeta del final del scroll):
      // es una celda de la rejilla de puertas, dentro
      // de las secciones de cada rol, con su llave de
      // siempre ('home-todas-secciones'). La puerta
      // duplicada muere — era uno de los síntomas del
      // «parche sobre parche» del diagnóstico E3. La
      // puerta «Datos para transferir» (CAMPO-G16) es
      // la otra celda histórica de la rejilla, con su
      // llave conservada ('home-datos-transferir').
      ..._seccionesMostrador(esDueno),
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
          child: DockMostrador(
          compacto: _dockCompacto,
          esDueno: esDueno,
          // 1.50 B8b-11: sin permiso CONOCIDO (foto cargada
          // y denegado), el Dock lo pinta; sin foto, el
          // chequeo al tocar de los handlers sigue mandando.
          servicioSinPermiso: !esDueno &&
              PermisosEntrenador().cargado &&
              !PermisosEntrenador().canVenderSuplementos,
          inscribirSinPermiso: !esDueno &&
              PermisosEntrenador().cargado &&
              !PermisosEntrenador().canInscribirClientes,
          onCobrar: () => _ir(const PagoScreen()),
          onServicio: () async {
            // 1.50 (A7a-20): candado antes del await del
            // permiso y mounted antes de navegar.
            if (_servicioEnCurso) return;
            _servicioEnCurso = true;
            try {
              if (await permisoOperativoOkConRefresco(
                  context,
                  () => PermisosEntrenador().canVenderSuplementos,
                  'vender servicios')) {
                if (!mounted) return;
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
            } finally {
              _servicioEnCurso = false;
            }
          },
          onPase: () => _ir(const PagoDiarioScreen()),
          onInscribir: () async {
            // 1.50 (A7a-20): ídem — candado antes del await
            // y mounted antes de navegar.
            if (_inscribirEnCurso) return;
            _inscribirEnCurso = true;
            try {
              if (await permisoOperativoOkConRefresco(
                  context,
                  () => PermisosEntrenador().canInscribirClientes,
                  'inscribir clientes')) {
                if (!mounted) return;
                _ir(const InscribirScreen());
              }
            } finally {
              _inscribirEnCurso = false;
            }
          },
          onSuplemento:
              esDueno ? () => _ir(const SuplementosScreen()) : null,
          onGasto: esDueno ? () => _ir(const GastosScreen()) : null,
          // 1.41 (recogida siempre visible): la puerta
          // «Recogida» vive en el Dock del dueño y NO
          // dentro de la banda EL DINERO — la banda no
          // se monta en cero total y la recogida
          // adelantada se quedaba sin puerta en la
          // principal (campo 2026-12-01).
          // 1.43 (campo de Jc, 2026-12-03): es además la
          // ÚNICA puerta de la principal — el botón que
          // la banda traía dentro (_zonaRecogidas) se
          // retiró: dos botones idénticos en la misma
          // pantalla para el mismo flujo.
          onRecogida:
              esDueno ? () => _registrarRecogidaPanel() : null,
        ),
        ),
      ],
    );
  }

  /// Menú de perfil de la cabecera del marco: cada acción
  /// cae en la pantalla de siempre.
  void _accionPerfilMarco(String accion) {
    switch (accion) {
      // 1.50 B8b-09: cada intención aterriza en SU sección
      // de Ajustes (perfil → Perfil; respaldo → Datos),
      // no las dos en la cabecera de la lista.
      case 'perfil':
        _ir(const AjustesScreen(seccionInicial: 'perfil'));
      case 'respaldo':
        _ir(const AjustesScreen(seccionInicial: 'respaldo'));
      case 'auditoria':
        _ir(const AuditoriaScreen());
      case 'diagnostico':
        _ir(const SaludSyncScreen());
      case 'ayuda':
        _ir(const AyudaScreen());
      case 'actualizaciones':
        // 1.44: la habitación del actualizador se abre
        // haya o no oferta — sin oferta pinta «Estás al
        // día» con la versión y el botón de buscar.
        unawaited(abrirActualizarApp(context));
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
      setState(() {
        _bloquesHoy = bloquesVisiblesEstacion(
            prefs.getStringList(kEstacionDiariaKey));
        _estacionLeida = true;
      });
    } catch (_) {
      // Sin preferencias, la estación enseña todo.
      if (mounted) setState(() => _estacionLeida = true);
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

  /// 1.48 (F3H-08): el esqueleto de primera carga con la
  /// geometría del mapa final: la banda héroe del rol
  /// (grafito, ~150 dp medidos de la banda real), el
  /// bloque de espera/atención (~120 dp de su tarjeta) y
  /// la rejilla de accesos (~110 dp de la rejilla real).
  // 1.49 (A7a-08): el parámetro esDueno que recibía no
  // lo leía nadie dentro (la forma es la misma para los
  // dos roles): fuera el parámetro engañoso.
  Widget _esqueletoMostrador() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          height: 150,
          decoration: BoxDecoration(
            color: AppColores.grafitoTactico
                .withValues(alpha: 0.55),
            borderRadius: BorderRadius.circular(AppRadio.lg),
          ),
        ),
        const SizedBox(height: AppEspacio.md),
        const SkeletonTarjeta(),
        const SizedBox(height: AppEspacio.md),
        const SkeletonLista(items: 2),
      ],
    );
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
    if (!_estacionLeida || (_cargando && _lastFetch == null)) {
      return [
        KeyedSubtree(
          key: const ValueKey('home-cargando-esqueleto'),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(
                AppEspacio.lg, AppEspacio.md, AppEspacio.lg, 0),
            // 1.48 (F3H-08): el esqueleto dibuja la FORMA
            // del mapa final por rol — héroe grafito,
            // bloque de espera/atención y rejilla de
            // accesos — con las alturas medidas de las
            // piezas reales que lo sustituyen, no
            // copiadas de ninguna propuesta.
            child: _esqueletoMostrador(),
          ),
        ),
      ];
    }
    if (esDueno) {
      return _VistaHoyDueno(
        bloquesHoy: _bloquesHoy,
        // E3-G (G-A): la banda de dinero fundida (hoy +
        // mes). En cero total pasa a null, como las
        // zonas 1 y 3 desde C4-02/DES-PR-05: la sección
        // no existe, sin hueco. 1.41 (recogida siempre
        // visible): eso YA no esconde la puerta de la
        // recogida — «Recogida» vive en el Dock del
        // dueño, fuera de la banda.
        // 1.48 (F3H-03): la franja de recogidas va PEGADA
        // bajo la banda, fuera de su cuerpo — si la banda
        // no se monta pero hay recogidas, la franja ocupa
        // igualmente este hueco.
        dinero: _dineroConRecogidas(),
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
        // 1.42 (INV-INICIO · §3): la tarjeta «Invitados ·
        // App Plus» en 3.ª posición — tras la Acción y
        // antes de las Puertas, visible sin bajar en un
        // día normal.
        // Pieza-2 (1.48): mientras el primer pase del dueño
        // no completa (sin foto), la tarjeta se pinta en
        // estado «cargando» en vez de dejar el hueco vacío
        // que parecía una desaparición; con foto —incluida
        // la última guardada que el pase sostiene— se pinta
        // la tarjeta normal.
        invitados: tarjetaInvitadosEnCargando(
                esDueno: true, tieneFoto: _fotoInvitados != null)
            ? const TarjetaInvitadosPlusCargando()
            : _tarjetaInvitadosInicio(),
        // E3-G (G-A): la rejilla de puertas del dueño.
        puertas: _rejillaPuertas(esDueno: true),
        onPersonalizar: _personalizarEstacion,
        // 1.39 (H-04): la foto de la bandeja para que el
        // texto de vacío no afirme una visibilidad falsa.
        porDecidirTiene: _bandejaTiene,
        // 1.50 (B1a-02): el intercambio condicionado.
        urgenciaReal: _hayUrgenciaRealMostrador,
      ).secciones();
    }
    return _VistaHoyEntrenador(
      bloquesHoy: _bloquesHoy,
      // 1.36 (136-1082): en cero y sin nada que atender,
      // la tarjeta del entrenador no se construye.
      // 1.37 (HOME-D12): en su lugar la vista pinta el
      // estado cero honesto con «Turnos de hoy».
      banda: _miTurnoEnCero ? null : _bandaTurno(),
      alertas: _tiraAlertas(),
      // E3-G (G-A): la rejilla de puertas también es
      // del entrenador (Turnos hoy | Datos para
      // transferir).
      puertas: _rejillaPuertas(esDueno: false),
      onPersonalizar: _personalizarEstacion,
      onTurnosHoy: () => _ir(const HubTurnosScreen()),
    ).secciones(context);
  }



  /// E3-G (dirección G-A, aprobada por Jc 2026-11-26):
  /// el BLOQUE PUERTAS — el Par Operativo sube a
  /// tarjeta de puertas con rejilla 2×2 y absorbe las
  /// dos puertas que faltaban para que cada destino
  /// viva UNA sola vez en la principal: «Panel del
  /// negocio» y «Todas las secciones». Mueren las dos
  /// copias de «Todas las secciones» (la fila fina
  /// fija bajo la línea de contexto, DES-PR-06, y la
  /// tarjeta del final del scroll): la puerta es la
  /// celda de la rejilla, con su llave de siempre
  /// ('home-todas-secciones'). Dueño: Turnos hoy ·
  /// Datos para transferir · Panel del negocio ·
  /// Todas las secciones. Entrenador: Turnos hoy ·
  /// Datos para transferir (su gramática de G-A). Sin
  /// tarjetas configuradas, la celda de datos no
  /// existe y la celda impar se expande al ancho
  /// entero (cero huecos, R4). Las llaves 'hoy-turnos'
  /// y 'home-datos-transferir' se conservan en sus
  /// celdas.
  /// 1.48 (F3H-06 · F2H-06): la rejilla pasa a POSICIONES
  /// FIJAS declaradas — Todos los turnos · Panel del negocio ·
  /// Todas las secciones · Datos para transferir — que no
  /// dependen de que existan datos bancarios: la puerta
  /// ausente deja su HUECO (la retícula no se recompone) y
  /// la celda impar conserva su medio ancho. «Turnos de
  /// hoy» cambia su icono a lista para no compartir signo
  /// con «Mi turno hoy» (schedule). 1.51 (B8b-08, palabra
  /// de Jc 2026-12-15): la puerta se renombra «Todos los
  /// turnos» — el nombre viejo colisionaba con «Mi turno
  /// hoy» y el Hub al que abre se titula igual.
  Widget _rejillaPuertas({required bool esDueno}) {
    final hayDatos = hayDatosTransferencia(
        _datosTransferencia['bandec'] ?? '',
        _datosTransferencia['bpa'] ?? '');
    final slots = <Widget?>[
      _puertaRejilla(
        key: const ValueKey('hoy-turnos'),
        icono: Icons.format_list_bulleted_rounded,
        etiqueta: 'Todos los turnos',
        onTap: () => _ir(const HubTurnosScreen()),
      ),
      if (esDueno)
        _puertaRejilla(
          key: const ValueKey('hoy-panel-negocio'),
          icono: Icons.dashboard_rounded,
          etiqueta: 'Panel del negocio',
          onTap: () => _ir(const DashboardScreen()),
        ),
      if (esDueno)
        _puertaRejilla(
          key: const ValueKey('home-todas-secciones'),
          icono: Icons.grid_view_rounded,
          etiqueta: 'Todas las secciones',
          onTap: () => _ir(const IndiceSeccionesScreen()),
        ),
      hayDatos
          ? _puertaRejilla(
              key: const ValueKey('home-datos-transferir'),
              icono: Icons.account_balance_rounded,
              etiqueta: 'Datos para transferir',
              onTap: _mostrarDatosTransferir,
            )
          : null,
    ];
    return Tarjeta(
      key: const ValueKey('hoy-puertas'),
      padding: const EdgeInsets.all(AppEspacio.sm),
      child: Column(
        children: [
          for (var f = 0; f < slots.length; f += 2) ...[
            if (f > 0) const SizedBox(height: AppEspacio.sm),
            // IntrinsicHeight: el Row con stretch vive
            // dentro del ListView del Mostrador (alto
            // sin cota) — sin la cota intrínseca el
            // layout revienta, como en el Par Operativo.
            IntrinsicHeight(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(
                      child: slots[f] ?? _celdaNeutraRejilla()),
                  const SizedBox(width: AppEspacio.sm),
                  Expanded(
                      child: f + 1 < slots.length
                          ? slots[f + 1] ?? _celdaNeutraRejilla()
                          : _celdaNeutraRejilla()),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  /// 1.50 (B1a-08): el relleno NEUTRO de la rejilla — la
  /// posición fija (F3H-06) se conserva y la celda impar NO
  /// se expande a ancho completo (F2H-06), pero el hueco ya
  /// no es un vacío muerto: una celda de la retícula, en la
  /// superficie atenuada de la casa, sin contenido ni toque.
  Widget _celdaNeutraRejilla() {
    return DecoratedBox(
      key: const ValueKey('hoy-puertas-neutra'),
      decoration: BoxDecoration(
        color: AppColores.borde(context).withValues(alpha: 0.35),
        borderRadius: BorderRadius.circular(AppRadio.md),
      ),
      child: const SizedBox.expand(),
    );
  }

  /// Una puerta de la rejilla: icono de marca arriba y
  /// rótulo debajo, centrados — la forma de «puerta» de
  /// G-A, distinta de la superficie de acción y de la
  /// banda de dinero. La celda entera es el toque
  /// (suelo táctil de la casa sobrado: la celda mide
  /// ~76 dp de alto).
  Widget _puertaRejilla({
    Key? key,
    required IconData icono,
    required String etiqueta,
    required VoidCallback onTap,
  }) {
    return InkWell(
      key: key,
      borderRadius: BorderRadius.circular(AppRadio.md),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(
            horizontal: AppEspacio.sm, vertical: AppEspacio.md),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(icono, size: 26, color: AppColores.naranja),
            const SizedBox(height: AppEspacio.xs),
            Text(etiqueta,
                textAlign: TextAlign.center,
                style: AppTexto.cuerpo
                    .copyWith(fontWeight: FontWeight.w600),
                maxLines: 2,
                overflow: TextOverflow.ellipsis),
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
  /// 1.48 (F3H-01): los problemas de salud del día, en
  /// orden de precedencia pintada (sin el fallo de base,
  /// que tiene su tarjeta fatal propia): fallo de sync >
  /// sin verificar (atención, buzón) > antigüedad de sync
  /// > espejo. Cada entrada lleva su texto de tira y su
  /// fila del detalle.
  // 1.49 (A7a-04): memoizado por contenido, como
  // _turnosSinReporteVisibles (D-17) — el getter se lee
  // varias veces por build (slot, _saludEsSync, detalle)
  // y reconstruía la lista en cada lectura.
  List<({String id, String texto})>? _psCache;
  String _psClave = '';

  List<({String id, String texto})> get _problemasSalud {
    final clave = '$_falloSync|${_atencion.sinVerificar}|'
        '$_planesSinVerificar|${_buzon.sinVerificar}|'
        '${_buzon.textoSinVerificar}|$_avisoSync|$_espejoProblema';
    if (_psCache == null || _psClave != clave) {
      _psClave = clave;
      _psCache = _calcularProblemasSalud();
    }
    return _psCache!;
  }

  List<({String id, String texto})> _calcularProblemasSalud() {
    final out = <({String id, String texto})>[];
    if (_falloSync != null) {
      out.add((
        id: 'sync-fallo',
        texto: _falloSync!.isNotEmpty
            ? _falloSync!
            : 'La sincronización falló. Revisa tu conexión e inténtalo de nuevo.',
      ));
    }
    if (_atencion.sinVerificar || _planesSinVerificar) {
      out.add((
        id: 'atencion',
        texto: 'Atención sin verificar: puede haber personas '
            'esperando que esta pantalla no está viendo.',
      ));
    }
    if (_buzon.sinVerificar) {
      out.add((
        id: 'buzon',
        texto: 'Buzón sin verificar: no se pudieron consultar '
            '${_buzon.textoSinVerificar}.',
      ));
    }
    if (_avisoSync != null) {
      out.add((id: 'sync-aviso', texto: '$_avisoSync'));
    }
    if (_espejoProblema) {
      out.add((
        id: 'espejo',
        texto: 'El espejo de clientes parece vacío: la lista '
            'puede estar incompleta.',
      ));
    }
    return out;
  }

  /// ¿La frescura textual de la línea de contexto cede?
  /// 1.50 (B1a-06): SOLO ante el aviso de antigüedad
  /// («sync-aviso») — ese aviso ya habla de la frescura.
  /// Ante un FALLO de sync la frescura se queda visible:
  /// es justo cuando más importa saber de cuándo son los
  /// datos. (Antes cedía también con «sync-fallo», X-2.)
  bool get _saludEsSync {
    final p = _problemasSalud;
    return p.isNotEmpty && p.first.id == 'sync-aviso';
  }

  /// El slot único de salud (F3H-01): tarjeta fatal solo
  /// para el fallo de base; para el resto, UNA tira fina
  /// con el asunto de mayor precedencia (+N si hay más)
  /// cuyo toque abre el detalle «Salud del día».
  Widget _slotSalud() {
    if (_falloCarga) return _bannerFalloBase();
    final problemas = _problemasSalud;
    if (problemas.isEmpty) return const SizedBox.shrink();
    final primero = problemas.first;
    final esFallo = primero.id == 'sync-fallo';
    return Padding(
      padding: const EdgeInsets.fromLTRB(
          AppEspacio.lg, AppEspacio.sm, AppEspacio.lg, 0),
      child: _tiraAvisoSync(
        color: esFallo ? AppColores.error : AppColores.alerta,
        icono: esFallo
            ? Icons.sync_problem_rounded
            : primero.id == 'espejo'
                ? Icons.find_in_page_rounded
                : Icons.warning_amber_rounded,
        // 1.50 (B1a-06): los asuntos REALES, nombrados, en
        // vez del «+N más» que no decía qué más pasaba; la
        // tira admite 2 líneas (3 en fallo) y la elipsis
        // corta lo que no quepa, con el detalle a un toque.
        texto: problemas.map((p) => p.texto).join(' · '),
        lineas: esFallo ? 3 : 2,
        onTap: _mostrarDetalleSalud,
      ),
    );
  }

  /// Una fila del detalle de salud: qué pasa, su detalle y
  /// su acción rotulada por alcance (F2H-04: fuera el
  /// «Reintentar» sin apellido).
  Widget _filaDetalleSalud({
    required IconData icono,
    required String titulo,
    required String detalle,
    required String accion,
    required VoidCallback alAccion,
  }) {
    return Padding(
      padding: const EdgeInsets.only(bottom: AppEspacio.md),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icono, size: 20, color: AppColores.naranja),
          const SizedBox(width: AppEspacio.sm),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(titulo,
                    style: AppTexto.cuerpo
                        .copyWith(fontWeight: FontWeight.w600)),
                Text(detalle, style: AppTexto.secundario),
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton(
                    onPressed: alAccion,
                    style: TextButton.styleFrom(
                      padding: EdgeInsets.zero,
                      minimumSize: const Size(48, 48),
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      alignment: Alignment.centerLeft,
                    ),
                    child: Text(accion),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// El detalle del slot de salud: una fila por problema,
  /// cada una con su acción. El espejo entra por aquí
  /// (vía callback a su tarjeta de diagnóstico), no como
  /// tarjeta propia en el scroll.
  Future<void> _mostrarDetalleSalud() async {
    await showDialog<void>(
      context: context,
      builder: (ctx) => DialogoApp(
        titulo: 'Salud del día',
        iconoTitulo: Icons.monitor_heart_rounded,
        contenido: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (_falloCarga)
              _filaDetalleSalud(
                icono: Icons.storage_rounded,
                titulo: 'La base de datos no se pudo abrir',
                detalle: 'Los números de esta pantalla pueden '
                    'salir en cero porque tus datos no se '
                    'pudieron leer.',
                accion: 'Reintentar la base',
                alAccion: () {
                  Navigator.pop(ctx);
                  _cargar(forceRefresh: true);
                },
              ),
            for (final p in _problemasSalud)
              switch (p.id) {
                'sync-fallo' => _filaDetalleSalud(
                    icono: Icons.sync_problem_rounded,
                    titulo: 'La sincronización falló',
                    detalle: p.texto,
                    accion: 'Reintentar la sincronización',
                    // 1.50 B8b-09: «Reintentar» REINTENTA
                    // (como su fila hermana «Sincronizar
                    // ahora») — antes solo navegaba a la
                    // cola y el rótulo prometía lo que no
                    // hacía.
                    alAccion: () {
                      Navigator.pop(ctx);
                      unawaited(SyncEngine.instance.run(forzar: true));
                      _ir(const ColaScreen());
                    },
                  ),
                'sync-aviso' => _filaDetalleSalud(
                    icono: Icons.warning_amber_rounded,
                    titulo: 'Sincronización pendiente',
                    detalle: p.texto,
                    accion: 'Sincronizar ahora',
                    alAccion: () {
                      Navigator.pop(ctx);
                      unawaited(SyncEngine.instance.run(forzar: true));
                      _ir(const ColaScreen());
                    },
                  ),
                'atencion' => _filaDetalleSalud(
                    icono: Icons.cloud_off_rounded,
                    titulo: 'Atención sin verificar',
                    detalle: 'No se pudieron consultar '
                        '${[
                      if (_atencion.textoSinVerificar.isNotEmpty)
                        _atencion.textoSinVerificar,
                      if (_planesSinVerificar)
                        'planes nutricionales pedidos',
                    ].join(' · ')}. Puede haber personas '
                        'esperando que esta pantalla no está viendo.',
                    accion: 'Reintentar la atención',
                    alAccion: () {
                      Navigator.pop(ctx);
                      _cargarAtencionDueno();
                    },
                  ),
                'buzon' => _filaDetalleSalud(
                    icono: Icons.cloud_off_rounded,
                    titulo: 'Buzón sin verificar',
                    detalle: 'No se pudieron consultar '
                        '${_buzon.textoSinVerificar}.',
                    accion: 'Reintentar el buzón',
                    alAccion: () {
                      Navigator.pop(ctx);
                      _cargarBuzonDueno();
                    },
                  ),
                _ => _filaDetalleSalud(
                    icono: Icons.find_in_page_rounded,
                    titulo: 'Espejo de clientes vacío',
                    detalle: p.texto,
                    accion: 'Revisar el diagnóstico',
                    alAccion: () {
                      Navigator.pop(ctx);
                      showDialog<void>(
                        context: context,
                        builder: (_) => const DialogoApp(
                          titulo: 'Diagnóstico del espejo',
                          contenido: TarjetaDiagnosticoEspejo(),
                        ),
                      );
                    },
                  ),
              },
            if (_falloCarga)
              _filaDetalleSalud(
                icono: Icons.backup_rounded,
                titulo: 'Respaldo',
                detalle: 'Si el fallo sigue, importa tu '
                    'respaldo desde Ajustes.',
                accion: 'Ir a Respaldo',
                alAccion: () {
                  Navigator.pop(ctx);
                  _ir(const AjustesScreen());
                },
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

  /// La tarjeta FATAL del fallo de base (F3H-01): primera
  /// frase en cuerpo, el resto en secundario y las dos
  /// salidas rotuladas — «Reintentar la base» (primario) e
  /// «Ir a Respaldo» (secundario), por fin la acción que
  /// su texto promete (F2H-04). Sin X: no se oculta
  /// mientras las cargas sigan fallando.
  Widget _bannerFalloBase() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(
          AppEspacio.lg, AppEspacio.md, AppEspacio.lg, 0),
      child: Tarjeta(
        color: AppColores.error.withValues(alpha: 0.12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(Icons.storage_rounded,
                    color: AppColores.error),
                const SizedBox(width: AppEspacio.sm),
                Expanded(
                  child: Text(
                    'La base de datos de este teléfono no se pudo abrir.',
                    style: AppTexto.cuerpo
                        .copyWith(fontWeight: FontWeight.w600),
                  ),
                ),
              ],
            ),
            const SizedBox(height: AppEspacio.sm),
            const Text(
              'Los números de esta pantalla pueden salir en cero '
              'porque tus datos no se pudieron leer. Si el fallo '
              'sigue tras reintentar, importa tu respaldo desde '
              'Ajustes.',
              style: AppTexto.secundario,
            ),
            const SizedBox(height: AppEspacio.sm),
            Row(
              children: [
                BotonPrimario(
                  texto: 'Reintentar la base',
                  expandido: false,
                  onPressed: () => _cargar(forceRefresh: true),
                ),
                const SizedBox(width: AppEspacio.sm),
                TextButton(
                  onPressed: () => _ir(const AjustesScreen()),
                  child: const Text('Ir a Respaldo'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  /// 1.41 (pieza 2, veredicto de campo de Jc
  /// 2026-11-30): el aviso de sync del Mostrador deja
  /// de ser una TARJETA enorme con una línea de texto
  /// y espacio muerto («La conexión está muy lenta»
  /// ocupaba media cabecera en rojo): pasa a una TIRA
  /// fina de una sola línea — icono, texto con elipsis
  /// y, en el fallo, su cierre — con el tinte de su
  /// significado. El toque y los destinos no cambian.
  Widget _tiraAvisoSync({
    required Color color,
    required IconData icono,
    required String texto,
    required VoidCallback onTap,
    // 1.50 (B1a-06): la tira respira — 2 líneas por defecto
    // (3 en el fallo de sync, que lo pasa el slot).
    int lineas = 2,
  }) {
    return Material(
      color: color.withValues(alpha: 0.12),
      borderRadius: BorderRadius.circular(AppRadio.sm),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(AppRadio.sm),
        // 1.50 (B10c-01): la tira garantiza 48 dp de alto
        // — con una línea medía ≈34 y es la ÚNICA puerta
        // al detalle de salud (regla de Jc: el aviso se
        // toca y abre su explicación). Y fuera el
        // parámetro onCerrar: era un parámetro MUERTO
        // (su único llamador, _slotSalud, nunca lo pasó;
        // su botón anidado de 32×32 jamás se pintó).
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 48),
          child: Padding(
            padding: const EdgeInsets.symmetric(
                horizontal: AppEspacio.md, vertical: AppEspacio.sm),
            child: Row(
              children: [
                Icon(icono, size: 18, color: color),
                const SizedBox(width: AppEspacio.sm),
                Expanded(
                  child: Text(
                    texto,
                    // 1.50 (B1a-06): antes maxLines 1 con
                    // elipsis — el asunto se cortaba a media
                    // frase en el teléfono real.
                    maxLines: lineas,
                    overflow: TextOverflow.ellipsis,
                    style: AppTexto.secundario,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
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

  /// La tarjeta del entrenador «Mi Turno Hoy».
  ///
  /// E3-G (dirección G-A, aprobada por Jc 2026-11-26):
  /// la tarjeta pasa a la BANDA DE DINERO — la misma
  /// superficie grafito del dueño — con su cobrado y
  /// su pendiente como cifras de la banda y su mes
  /// como pie, en la gramática de G-A para el
  /// entrenador (su tira de alertas y su «Mi Turno
  /// Hoy» se quedan; las puertas van en la rejilla).
  /// Sin tocar un solo dato ni destino de la
  /// composición de la 1.39: (1) la banda de turnos
  /// sin cerrar sigue ENCIMA de la tarjeta; (2) las
  /// cuatro cifras van en rejilla 2×2 con filetes —
  /// «Cobrado hoy» plano, sin flecha ni fondo, como
  /// manda T116; «A entregar» con el tinte ámbar de
  /// «efectivo esperando»; (3) el botón de acción del
  /// turno (Abrir/Cerrar) en su propia fila bajo la
  /// cabecera (M1-04: en la fila del título lo
  /// estrangulaba a 360 dp); (4) «Mi nómina» como pie
  /// a ancho completo, gobernado por can_view_payroll
  /// como su celda hermana (M1-07/H-08: la puerta
  /// única del entrenador es MiNominaScreen).
  Widget _bandaTurno() {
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
      final fileteBanda = Colors.white.withValues(alpha: 0.12);
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // La banda de turnos sin cerrar, ENCIMA de la
          // tarjeta (devuelve shrink cuando no hay).
          _turnosPendientesCard(),
          Tarjeta(
            color: AppColores.grafitoTactico,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: InkWell(
                        borderRadius:
                            BorderRadius.circular(AppRadio.md),
                        // 1.48 (F3H-09): con el estado sin
                        // leer, la cabecera NO navega: dice
                        // «Sin leer el estado» y su toque
                        // reintenta la carga.
                        onTap: _turnoSinLeer && _turnoActual == null
                            ? () => _cargar(forceRefresh: true)
                            : () => _ir(const MiTurnoScreen()),
                        // 1.23 B11: el área tocable de la
                        // cabecera mide 48 con el contenido
                        // centrado (el dibujo no cambia).
                        child: ConstrainedBox(
                          constraints:
                              const BoxConstraints(minHeight: 48),
                          child: Center(
                            child: Row(
                              children: [
                                const Icon(Icons.schedule_rounded,
                                    size: 18,
                                    color: AppColores.fantasmaBarra),
                                const SizedBox(width: 8),
                                Flexible(
                                  child: Text(
                                      _turnoSinLeer &&
                                              _turnoActual == null
                                          ? 'Sin leer el estado — '
                                              'toca para reintentar'
                                          : 'Mi turno hoy',
                                      maxLines: 1,
                                      overflow:
                                          TextOverflow.ellipsis,
                                      style: AppTexto.subtitulo
                                          .copyWith(
                                              color: Colors.white)),
                                ),
                                const SizedBox(width: 4),
                                const Icon(
                                    Icons.chevron_right_rounded,
                                    color: AppColores.fantasmaBarra,
                                    size: 18),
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
                // en su PROPIA fila, alineada a la
                // derecha: en la fila del título, a
                // 360 dp el título quedaba estrangulado.
                // 1.48 (F3H-09): la acción Abrir/Cerrar
                // turno gana su fila propia a ANCHO
                // COMPLETO (48 dp): sale de la esquina.
                if (accion != null) ...[
                  const SizedBox(height: AppEspacio.xs),
                  SizedBox(
                    width: double.infinity,
                    child: accion,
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
                      // flecha ni superficie.
                      Expanded(
                          child: _datoBanda(
                              'Cobrado hoy',
                              fmtMonto(_cobradoHoy),
                              AppColores.esmeralda)),
                      Container(width: 1, color: fileteBanda),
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
                                  child: _datoBanda(
                                      'A entregar',
                                      fmtMonto(_pendiente),
                                      AppColores.ambarTactico,
                                      detalle: _pendienteUsd > 0
                                          ? '+ ${fmtMonto(_pendienteUsd)} USD'
                                          : null),
                                )
                              : _datoBandaTappable(
                                  'A entregar',
                                  fmtMonto(_pendiente),
                                  AppColores.ambarTactico,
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
                Divider(height: AppEspacio.md, color: fileteBanda),
                // 1.41 (pieza 8, pedido de Jc 2026-11-30):
                // «Pagaron el mes» deja de ser una celda
                // más de la rejilla: es la cifra
                // protagonista de la banda del entrenador
                // (número grande, su % de activos y la
                // fila entera como puerta a la lista),
                // porque para él esa cifra es su medidor
                // de nómina.
                // 1.48 (F3H-09): el mes en PAREJA de
                // celdas con la gramática común (F3H-04):
                // «Pagaron el mes» (36 naranja → lista) |
                // «Mi base del mes» como ÚNICA puerta a
                // Mi Nómina — sale el botón «Mi nómina»
                // duplicado (F2H-08). Si el conteo está
                // sin leer, la zona colapsa a ancho
                // completo sin-leer y la base no se pinta
                // (F2H-10).
                if (_pagaronMesSinLeer)
                  // 20×20 T2 · S01-10: sin leer, la cifra
                  // protagonista es «—» (la gramática de la
                  // casa: «Cobrado hoy» sin leer hace igual),
                  // no el conteo viejo o en cero, que se
                  // leía como conteo real.
                  _datoBanda(
                    'Pagaron el mes',
                    '—',
                    AppColores.naranja,
                    detalle: 'No se pudo leer el conteo del mes',
                    alReintentar: () => _cargar(forceRefresh: true),
                  )
                else
                  IntrinsicHeight(
                    child: Row(
                      crossAxisAlignment:
                          CrossAxisAlignment.stretch,
                      children: [
                        Expanded(child: _celdaPagaronMesEntrenador()),
                        if (puedeNomina) ...[
                          Container(width: 1, color: fileteBanda),
                          Expanded(
                              child: _datoBandaTappable(
                                  'Mi base del mes (×$_tarifaMes)',
                                  fmtMonto(_pagaronMes * _tarifaMes),
                                  AppColores.esmeralda,
                                  () => _ir(const MiNominaScreen()))),
                        ],
                      ],
                    ),
                  ),
              ],
            ),
          ),
        ],
      );
  }

  /// 1.48 (F3H-09): la celda «Pagaron el mes» del
  /// entrenador en la pareja del mes — la gramática de la
  /// cifra protagonista (rótulo y chevron arriba, la cifra
  /// en naranja 36/w800, el detalle debajo) y la celda
  /// entera como puerta a la lista (PagaronMesScreen).
  Widget _celdaPagaronMesEntrenador() {
    final pct = porcentajeSaludMes(_pagaronMes, _activosMes);
    return InkWell(
      key: const ValueKey('hoy-pagaron-mes'),
      borderRadius: BorderRadius.circular(AppRadio.md),
      onTap: () => _ir(const PagaronMesScreen()),
      child: Padding(
        padding: const EdgeInsets.all(AppEspacio.sm),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text('Pagaron el mes',
                      style: AppTexto.secundario.copyWith(
                          color: AppColores.fantasmaBarra)),
                ),
                const Icon(Icons.chevron_right_rounded,
                    size: 22, color: AppColores.fantasmaBarra),
              ],
            ),
            Text('$_pagaronMes',
                style: AppTexto.display.copyWith(
                    fontSize: 36,
                    height: 1.0,
                    fontWeight: FontWeight.w800,
                    color: AppColores.naranja)),
            const SizedBox(height: AppEspacio.xs),
            Text(
              _activosMes > 0
                  ? '${pct ?? 0} % de $_activosMes activos'
                  : 'sin activos cargados',
              style: AppTexto.metadato
                  .copyWith(color: AppColores.fantasmaBarra),
            ),
          ],
        ),
      ),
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

  /// 1.41 (pieza 6): el total de ACCIÓN de la bandeja
  /// (alCambiarConteoAccion de BandejaPorDecidir):
  /// sus decisiones verificadas SIN las alertas de
  /// catálogo, que son informativas. Es el sumando de
  /// la bandeja en el titular «N cosas te esperan»
  /// (conteoTitularEspera): el titular cuenta solo lo
  /// que exige la mano del dueño. (El canal E3-G del
  /// total crudo, alCambiarConteo, deja de consumirse
  /// aquí: era el que inflaba el titular con el
  /// catálogo; la bandeja lo conserva para su propio
  /// titular.)
  int _bandejaConteoAccion = 0;

  /// 1.41 (pieza 7): la foto de recogidas del panel
  /// «El dinero» — por entrenador, su «en mano por
  /// entregar» y su «recogido sin aplicar», por
  /// moneda (filasRecogidasPanel). La carga un segundo
  /// pase del dueño (_cargarRecogidasPanel), como el
  /// Buzón: no bloquea el pintado.
  List<
      ({
        int telegramId,
        String nombre,
        double enManoCup,
        double enManoUsd,
        double sinAplicarCup,
        double sinAplicarUsd
      })> _recogidasPanel = const [];
  int _recogidasGen = 0;
  bool _recogidaPanelEnCurso = false;

  // 1.50 (A7a-20): candados de reentrada de las puertas del
  // Dock y del diálogo de datos para transferir — la bandera
  // se pone ANTES del await de permiso/lectura (el patrón de
  // _registrarRecogidaPanel), para que un doble toque no
  // apile dos pantallas ni dos diálogos.
  bool _servicioEnCurso = false;
  bool _inscribirEnCurso = false;
  bool _datosTransferirEnCurso = false;

  /// 1.48 (F3H-03): la franja de recogidas nace colapsada;
  /// el detalle por entrenador vive en el desplegado.
  bool _recogidasDesplegadas = false;

  /// 1.48 (F3H-03): la foto pintada es la ANTERIOR (el
  /// último pase falló y se conserva la buena): la marca
  /// se dice solo dentro del desplegado de la franja.
  bool _recogidasFotoAnterior = false;

  /// E3-G (G-A): los rótulos NUMERADOS de zona («1 ·
  /// El dinero de hoy» / «2 · Requiere tu acción» /
  /// «3 · Tu mes») se jubilan con la organización que
  /// nombraban — G-A manda: sin rótulos numerados; cada
  /// bloque se nombra por lo que es («Te espera», «El
  /// dinero») o la forma ya lo dice. _etiquetaZona, su
  /// pintor desde la 1.35, sale con ellos.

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

  /// E3-G (G-A): ¿la banda de dinero no tiene NADA que
  /// enseñar? Sin cifras de hoy (el predicado de la
  /// Zona 1) y sin ninguna fila del mes (el predicado
  /// de la Zona 3: DES-PR-05 con la corrección M1-03a —
  /// la fila sin leer SÍ cuenta como contenido, un
  /// fallo de lectura no es un cero). Solo entonces su
  /// slot va en null y la banda no existe.
  /// 1.48 (F3H-03): ¿la BANDA (sin la franja de recogidas,
  /// que ya vive fuera) no tiene nada que enseñar?
  bool get _bandaSinRecogidasVacia =>
      _zonaDineroVacia &&
      _pagaronMes == 0 &&
      _pagoEntrenadoresNeto <= 0 &&
      !_pagaronMesSinLeer &&
      !_pagoEntrenadoresNetoSinLeer;

  /// La banda del dinero y, pegada debajo, la franja de
  /// recogidas (F3H-03): dos piezas del mismo hueco de la
  /// vista; null solo si ninguna de las dos existe.
  Widget? _dineroConRecogidas() {
    final hayBanda = _falloCarga || !_bandaSinRecogidasVacia;
    final hayFranja = _recogidasPanel.isNotEmpty;
    if (!hayBanda && !hayFranja) return null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (hayBanda) _bandaDinero(),
        if (hayFranja) ...[
          if (hayBanda) const SizedBox(height: AppEspacio.sm),
          _franjaRecogidas(),
        ],
      ],
    );
  }

  /// 1.48 (F3H-03 · F2H-09): la franja «Recogido sin
  /// aplicar» — ligera, pegada bajo la banda grafito,
  /// visible SOLO con filas y colapsada: una fila con el
  /// rótulo y el TOTAL a la derecha mandando sobre cada
  /// nombre. Al desplegar: tope 3 entrenadores (nombre a
  /// la izquierda, importe a la derecha con su peso y su
  /// ámbar según «en mano» o «sin aplicar»), «… y N más»
  /// y la marca «foto anterior» solo aquí dentro. La
  /// lógica de dinero no se toca: pinta la misma foto de
  /// DIN-A (_recogidasPanel).
  Widget _franjaRecogidas() {
    var totalSinCup = 0.0;
    var totalSinUsd = 0.0;
    for (final f in _recogidasPanel) {
      totalSinCup += f.sinAplicarCup;
      totalSinUsd += f.sinAplicarUsd;
    }
    final totalTxt = [
      if (totalSinCup > 0.01) '${fmtMonto(totalSinCup)} CUP',
      if (totalSinUsd > 0.01) '${fmtMonto(totalSinUsd)} USD',
    ].join(' · ');
    String importe(double enMano, double sinAplicar, String moneda) =>
        [
          if (sinAplicar > 0.01)
            'sin aplicar ${fmtMonto(sinAplicar)} $moneda',
          if (enMano > 0.01) 'en mano ${fmtMonto(enMano)} $moneda',
        ].join(' · ');
    return Tarjeta(
      key: const ValueKey('hoy-franja-recogidas'),
      padding: const EdgeInsets.symmetric(
          horizontal: AppEspacio.md, vertical: AppEspacio.sm),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          InkWell(
            borderRadius: BorderRadius.circular(AppRadio.sm),
            onTap: () => setState(
                () => _recogidasDesplegadas = !_recogidasDesplegadas),
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 48),
              child: Row(
                children: [
                  Expanded(
                    child: Text('Recogido sin aplicar',
                        style: AppTexto.cuerpo
                            .copyWith(fontWeight: FontWeight.w600)),
                  ),
                  if (totalTxt.isNotEmpty)
                    Text(totalTxt,
                        style: AppTexto.cuerpo.copyWith(
                            fontWeight: FontWeight.w800,
                            color: AppColores.ambarTactico)),
                  const SizedBox(width: AppEspacio.xs),
                  Icon(
                      _recogidasDesplegadas
                          ? Icons.expand_less_rounded
                          : Icons.expand_more_rounded,
                      size: 20,
                      color: AppColores.textoSecundario(context)),
                ],
              ),
            ),
          ),
          if (_recogidasDesplegadas) ...[
            const Divider(height: 1),
            for (final f in _recogidasPanel.take(3)) ...[
              const SizedBox(height: AppEspacio.sm),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Text(f.nombre,
                        style: AppTexto.cuerpo
                            .copyWith(fontWeight: FontWeight.w600)),
                  ),
                  const SizedBox(width: AppEspacio.sm),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      if (importe(f.enManoCup, f.sinAplicarCup, 'CUP')
                          .isNotEmpty)
                        Text(
                            importe(f.enManoCup, f.sinAplicarCup, 'CUP'),
                            style: AppTexto.secundario.copyWith(
                                fontWeight: FontWeight.w600,
                                color: AppColores.ambarTactico)),
                      if (importe(f.enManoUsd, f.sinAplicarUsd, 'USD')
                          .isNotEmpty)
                        Text(
                            importe(f.enManoUsd, f.sinAplicarUsd, 'USD'),
                            style: AppTexto.secundario.copyWith(
                                fontWeight: FontWeight.w600,
                                color: AppColores.ambarTactico)),
                    ],
                  ),
                ],
              ),
            ],
            if (_recogidasPanel.length > 3) ...[
              const SizedBox(height: AppEspacio.sm),
              Text('… y ${_recogidasPanel.length - 3} más',
                  style: AppTexto.secundario),
            ],
            if (_recogidasFotoAnterior) ...[
              const SizedBox(height: AppEspacio.sm),
              Text('Foto anterior: el último pase no se pudo leer.',
                  style: AppTexto.metadato),
            ],
          ],
        ],
      ),
    );
  }

  bool get _bandaDineroVacia =>
      _zonaDineroVacia &&
      _pagaronMes == 0 &&
      _pagoEntrenadoresNeto <= 0 &&
      !_pagaronMesSinLeer &&
      // 1.41 (pieza 7): un «recogido sin aplicar» sin
      // más cifras también es contenido del panel — la
      // recogida anticipada nunca queda invisible tras
      // el piso 0 del pendiente.
      // N141-03-02: la guarda mira el panel ENTERO, no
      // solo el sin-aplicar — una fila también nace del
      // «en mano» (CUP/USD) y esas fuentes no son las de
      // _zonaDineroVacia (la venta de servicio aún en
      // cola local crea fila sin que pendientePorEntrenador
      // la vea): paridad 1:1 entre la guarda y la fuente
      // que pinta _zonaRecogidas.
      _recogidasPanel.isEmpty &&
      !_pagoEntrenadoresNetoSinLeer;

  /// E3-G (dirección G-A, aprobada por Jc 2026-11-26):
  /// el BLOQUE DINERO del dueño — UNA banda ancha
  /// grafito (la superficie oscura de la casa) con
  /// «Cobrado hoy» como cifra protagonista, «Por
  /// recoger» como segunda cifra en ámbar y, como pie
  /// de la misma banda, las dos filas de «Tu mes» en
  /// mini. El dinero de hoy y el del mes dejan de ser
  /// dos tarjetas separadas por tres bloques: son una
  /// sola superficie de dinero. 1.41 (pieza 5): la
  /// banda ABRE la pantalla, por delante de «Te
  /// espera» (veredicto de campo de Jc 2026-11-30).
  /// La banda se construye con lo que haya (cero
  /// huecos): sin cobrado ni pendiente, las cifras de
  /// hoy no existen y el pie del mes manda; con todo
  /// en cero la banda no se monta (su slot va en null,
  /// como las zonas 1 y 3 de la 1.39). Cada cifra toca
  /// → su pantalla de siempre: cobrado → Panel del
  /// negocio, pendiente → Entregas pendientes, y las
  /// filas del pie → PagaronMes y Nómina. Las llaves
  /// 'hoy-dinero' y 'hoy-por-recoger' se conservan
  /// sobre sus cifras.
  /// Una celda del pie de mes en pareja (F3H-02): la
  /// gramática común de la banda (rótulo con su chevron de
  /// puerta, cifra, detalle) en media rejilla.
  Widget _celdaMesBanda({
    required String titulo,
    required String cifra,
    required String detalle,
    required VoidCallback alTocar,
  }) {
    return InkWell(
      borderRadius: BorderRadius.circular(AppRadio.sm),
      onTap: alTocar,
      child: Padding(
        padding: const EdgeInsets.all(AppEspacio.sm),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(titulo,
                      style: AppTexto.metadato.copyWith(
                          color: AppColores.fantasmaBarra)),
                ),
                const Icon(Icons.chevron_right_rounded,
                    size: 18, color: AppColores.fantasmaBarra),
              ],
            ),
            Text(cifra,
                style: AppTexto.tituloPagina.copyWith(
                    // 1.50 (B1a-05): la banda tiene UNA sola
                    // cifra protagonista (el 36 de «Cobrado
                    // hoy»); las celdas del mes bajan a 17/w700
                    // para no competir con ella.
                    fontSize: 17,
                    fontWeight: FontWeight.w700,
                    color: AppColores.naranja)),
            Text(detalle,
                style: AppTexto.metadato
                    .copyWith(color: AppColores.fantasmaBarra)),
          ],
        ),
      ),
    );
  }

  Widget _bandaDinero() {
    // 1.48 (X-13 · oro de la propuesta 4): con la base
    // entera caída, el héroe NO pinta cifras heredadas:
    // pinta «— · Sin leer» y su toque abre el detalle de
    // salud. (Las filas sueltas conservan el patrón de
    // cifra sostenida con marca de P-GES-08/51.)
    if (_falloCarga) {
      return Tarjeta(
        key: const ValueKey('hoy-banda-dinero'),
        color: AppColores.grafitoTactico,
        child: InkWell(
          borderRadius: BorderRadius.circular(AppRadio.md),
          onTap: _mostrarDetalleSalud,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('EL DINERO',
                  style: AppTexto.metadato.copyWith(
                    fontWeight: FontWeight.w700,
                    letterSpacing: 1.1,
                    color: AppColores.fantasmaBarra,
                  )),
              const SizedBox(height: AppEspacio.sm),
              _datoBanda('Cobrado hoy', '—', AppColores.naranja,
                  detalle: 'Sin leer'),
            ],
          ),
        ),
      );
    }
    final hayCobrado = _cobradoHoy > 0;
    final hayPendiente = _porRecoger > 0 || _pendienteUsd > 0;
    final pct = porcentajeSaludMes(_pagaronMes, _activosMes);
    // La gramática de cero por fila de la 1.39 (H-02):
    // una métrica del mes leída en cero no pinta su
    // fila solo porque la otra traiga cifra; la fila
    // sin leer SÍ se pinta y lo dice (M1-03a).
    final mostrarPagaron = _pagaronMes > 0 || _pagaronMesSinLeer;
    final mostrarNeto =
        _pagoEntrenadoresNeto > 0 || _pagoEntrenadoresNetoSinLeer;
    final hayMes = mostrarPagaron || mostrarNeto;
    // 1.48 (F3H-02): con alguna métrica del mes sin leer,
    // la zona del mes colapsa a ancho completo y ninguna
    // de sus filas navega (su reintento vive en la fila).
    final mesSinLeer =
        _pagaronMesSinLeer || _pagoEntrenadoresNetoSinLeer;
    return Tarjeta(
      key: const ValueKey('hoy-banda-dinero'),
      color: AppColores.grafitoTactico,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('EL DINERO',
              style: AppTexto.metadato.copyWith(
                fontWeight: FontWeight.w700,
                letterSpacing: 1.1,
                color: AppColores.fantasmaBarra,
              )),
          const SizedBox(height: AppEspacio.sm),
          // 1.48 (F3H-02): orden fijo APILADO — «Cobrado
          // hoy» y «Por recoger» siempre a ancho completo
          // en ese orden; fuera el modo 62/38 según ancho
          // o USD (X-4): el ojo baja siempre igual y la
          // geometría ya no salta por 1 dp de ancho.
          if (hayCobrado) _cifraCobradoBanda(),
          if (hayCobrado && hayPendiente)
            const SizedBox(height: AppEspacio.sm),
          if (hayPendiente) _cifraPendienteBanda(),
          if (hayMes) ...[
            const SizedBox(height: AppEspacio.sm),
            Divider(
                height: 1,
                color: Colors.white.withValues(alpha: 0.12)),
            const SizedBox(height: AppEspacio.sm),
            if (mesSinLeer) ...[
              // Zona colapsada: filas a ancho completo,
              // sin navegación, cada una con su reintento
              // en la propia fila (F2H-10: también el neto).
              if (mostrarPagaron)
                _filaMiniMes(
                  titulo: 'Pagaron el mes',
                  detalle: _pagaronMesSinLeer
                      ? 'No se pudo leer el conteo del mes'
                      : _activosMes > 0
                          ? '${pct ?? 0} % de $_activosMes activos'
                          : 'sin activos cargados',
                  // 20×20 T2 · S01-10: con el conteo sin
                  // leer, la cifra es «—», no el número
                  // anterior (la fila solo colapsa si ALGUNA
                  // métrica falló: si la que falló es el
                  // neto, el conteo leído sí se pinta).
                  cifra: _pagaronMesSinLeer ? '—' : '$_pagaronMes',
                  alTocar: null,
                  alReintentar: _pagaronMesSinLeer
                      ? () => _cargar(forceRefresh: true)
                      : null,
                ),
              if (mostrarPagaron && mostrarNeto)
                Divider(
                    height: 1,
                    indent: AppEspacio.lg,
                    color: Colors.white.withValues(alpha: 0.12)),
              if (mostrarNeto)
                _filaMiniMes(
                  titulo: 'Pago de entrenadores',
                  detalle: _pagoEntrenadoresNetoSinLeer
                      ? 'No se pudo leer el neto del mes'
                      : 'Estimado del mes · toca para la nómina',
                  cifra: _pagoEntrenadoresNeto <= 0
                      ? '—'
                      : fmtMonto(_pagoEntrenadoresNeto),
                  alTocar: null,
                  alReintentar: _pagoEntrenadoresNetoSinLeer
                      ? () => _cargar(forceRefresh: true)
                      : null,
                ),
            ] else
              // Pie de mes en PAREJA de celdas (F3H-02):
              // las dos cifras cortas se comparan de un
              // vistazo y la banda baja de alto.
              IntrinsicHeight(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (mostrarPagaron)
                      Expanded(
                        child: _celdaMesBanda(
                          titulo: 'Pagaron el mes',
                          cifra: '$_pagaronMes',
                          detalle: _activosMes > 0
                              ? '${pct ?? 0} % de $_activosMes activos'
                              : 'sin activos cargados',
                          alTocar: () =>
                              _ir(const PagaronMesScreen()),
                        ),
                      ),
                    if (mostrarPagaron && mostrarNeto)
                      Container(
                          width: 1,
                          color: Colors.white.withValues(alpha: 0.12)),
                    if (mostrarNeto)
                      Expanded(
                        child: _celdaMesBanda(
                          titulo: 'Pago de entrenadores',
                          cifra: _pagoEntrenadoresNeto <= 0
                              ? '—'
                              : fmtMonto(_pagoEntrenadoresNeto),
                          detalle: 'Estimado del mes',
                          alTocar: () => _ir(const NominaScreen()),
                        ),
                      ),
                  ],
                ),
              ),
          ],
        ],
      ),
    );
  }

  /// 1.41 (pieza 7, pedido de Jc 2026-11-30): la zona
  /// de RECOGIDAS del panel «El dinero» — el botón
  /// «Registrar recogida» abre el MISMO flujo
  /// compartido de Caja (registrarRecogidaDesdeRoster:
  /// entrenador, monto, moneda CUP/USD, anulable
  /// desde su pantalla), sin salir del Mostrador. Y
  /// la posición de efectivo por entrenador se lee en
  /// dos cifras: lo que aún tiene en mano por
  /// entregar y lo recogido sin aplicar, por moneda,
  /// con el total de lo recogido sin aplicar. Solo
  /// aparecen los entrenadores con alguna cifra (la
  /// regla de la casa: filas en cero no aparecen) y
  /// cada cifra en cero dentro de su línea tampoco se
  /// dice — nada más que esas dos cifras por
  /// entrenador.
  /// 1.41 (pieza 7): la puerta de recogida de la
  /// principal — la baldosa «Recogida» del Dock (desde
  /// la 1.43 es la única puerta de esta pantalla: el
  /// botón que vivía dentro de la banda se retiró por
  /// duplicado, campo de Jc 2026-12-03). Corre el
  /// flujo compartido y, si la recogida quedó
  /// registrada, recarga la principal (el dinero se
  /// mueve en el acto, como al liquidar desde la
  /// bandeja). El candado anti-doble-toque es el de
  /// las demás puertas de la casa.
  Future<void> _registrarRecogidaPanel() async {
    if (_recogidaPanelEnCurso) return;
    _recogidaPanelEnCurso = true;
    try {
      final ok = await registrarRecogidaDesdeRoster(context);
      if (ok && mounted) await _cargar(forceRefresh: true);
    } finally {
      _recogidaPanelEnCurso = false;
    }
  }

  /// La cifra protagonista de la banda de dinero:
  /// «Cobrado hoy» en naranja 36/w800 (su forma de la
  /// 1.36/1.38, intacta) con su desglose SIN ceros
  /// debajo, en la voz clara sobre grafito. La cifra
  /// entera es la puerta al Panel del negocio, como en
  /// la 1.39 (M1-06).
  Widget _cifraCobradoBanda() {
    final estiloDetalle = AppTexto.secundario
        .copyWith(color: AppColores.fantasmaBarra);
    final estiloFuerte = TextStyle(
        fontWeight: FontWeight.w600, color: Colors.white);
    return InkWell(
      key: const ValueKey('hoy-dinero'),
      borderRadius: BorderRadius.circular(AppRadio.md),
      onTap: () => _ir(const DashboardScreen()),
      child: Padding(
        padding: const EdgeInsets.symmetric(
            vertical: AppEspacio.xs),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                Text('Cobrado hoy', style: estiloDetalle),
                const Spacer(),
                const Icon(Icons.chevron_right_rounded,
                    size: 22, color: AppColores.fantasmaBarra),
              ],
            ),
            // La cifra va SOLA (con la palabra «cobrados»
            // al lado desbordaba en la celda del 62 % a
            // 420 dp con 6 dígitos, cazado en la 1.39):
            // el rótulo ya dice «Cobrado hoy» y el
            // desglose lleva el contexto.
            Text(fmtMonto(_cobradoHoy),
                style: AppTexto.display.copyWith(
                    fontSize: 36,
                    height: 1.0,
                    fontWeight: FontWeight.w800,
                    color: AppColores.naranja)),
            const SizedBox(height: AppEspacio.xs),
            Text.rich(
              TextSpan(
                style: estiloDetalle,
                children: [
                  if (_cobradoHoyTr <= 0) ...[
                    const TextSpan(text: 'Todo en '),
                    TextSpan(text: 'efectivo', style: estiloFuerte),
                  ] else if (_cobradoHoyEf <= 0) ...[
                    const TextSpan(text: 'Todo por '),
                    TextSpan(
                        text: 'transferencia', style: estiloFuerte),
                  ] else ...[
                    const TextSpan(text: 'En mano '),
                    TextSpan(
                        text: fmtMonto(_cobradoHoyEf),
                        style: estiloFuerte),
                    const TextSpan(text: ' · En cuenta '),
                    TextSpan(
                        text: fmtMonto(_cobradoHoyTr),
                        style: estiloFuerte),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// La segunda cifra de la banda: «Por recoger» en
  /// ámbar (el color de «efectivo esperando» de la
  /// casa), puerta entera al detalle de entregas
  /// pendientes, como en la 1.39 (H-03).
  Widget _cifraPendienteBanda() {
    return InkWell(
      key: const ValueKey('hoy-por-recoger'),
      borderRadius: BorderRadius.circular(AppRadio.md),
      onTap: () => _ir(const PendienteScreen()),
      child: Padding(
        padding: const EdgeInsets.symmetric(
            vertical: AppEspacio.xs),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text('Por recoger',
                      style: AppTexto.secundario.copyWith(
                          color: AppColores.fantasmaBarra)),
                  Text(
                    _porRecoger > 0
                        ? '${fmtMonto(_porRecoger)} CUP'
                        : '${fmtMonto(_pendienteUsd)} USD',
                    style: AppTexto.subtitulo.copyWith(
                        // 1.50 (B1a-05): «Por recoger» SUBE de
                        // tamaño/peso (22/w800) — es dinero en
                        // mano de otros, la segunda cifra de la
                        // banda. Su color ámbar no se toca, y
                        // el naranja de «Cobrado hoy» tampoco:
                        // el ajuste es de jerarquía, no de paleta.
                        fontSize: 22,
                        fontWeight: FontWeight.w800,
                        color: AppColores.ambarTactico),
                  ),
                  // Subtítulo CORTO (H-03): el largo
                  // envolvía 4-5 líneas en la columna del
                  // 38 %; el detalle vive en su pantalla.
                  Text(
                    'En mano de entrenadores'
                    '${_porRecoger > 0 && _pendienteUsd > 0 ? ' · + ${fmtMonto(_pendienteUsd)} USD' : ''}',
                    style: AppTexto.metadato
                        .copyWith(color: AppColores.fantasmaBarra),
                  ),
                ],
              ),
            ),
            const Icon(Icons.chevron_right_rounded,
                size: 22, color: AppColores.fantasmaBarra),
          ],
        ),
      ),
    );
  }

  /// Una fila mini del pie de la banda (el «Tu mes» de
  /// la 1.39 en su forma de pie): título y detalle a la
  /// izquierda en la voz sobre grafito, la cifra a la
  /// derecha en naranja y el chevron de puerta. La fila
  /// entera es el toque, como en _filaPulso.
  Widget _filaMiniMes({
    required String titulo,
    required String detalle,
    required String cifra,
    required VoidCallback? alTocar,
    // Reintento en la propia fila cuando su dato no se
    // pudo leer (H-11); null en el estado normal.
    VoidCallback? alReintentar,
  }) {
    return InkWell(
      onTap: alTocar,
      borderRadius: BorderRadius.circular(AppRadio.sm),
      child: Padding(
        padding: const EdgeInsets.symmetric(
            vertical: AppEspacio.md),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(titulo,
                      style: AppTexto.cuerpo.copyWith(
                          fontWeight: FontWeight.w600,
                          color: Colors.white)),
                  Text(detalle,
                      style: AppTexto.metadato.copyWith(
                          color: AppColores.fantasmaBarra)),
                  if (alReintentar != null)
                    Align(
                      alignment: Alignment.centerLeft,
                      child: TextButton(
                        onPressed: alReintentar,
                        // 1.50 (B10c-02): «Reintentar» era
                        // el blanco más pequeño de la banda
                        // (shrinkWrap: el alto del texto) y
                        // en el estado sin-leer es el ÚNICO
                        // gesto útil de la fila: lleva el
                        // suelo de 48 de la casa.
                        style: TextButton.styleFrom(
                          padding: const EdgeInsets.symmetric(
                              horizontal: AppEspacio.sm),
                          minimumSize: const Size(48, 48),
                          tapTargetSize:
                              MaterialTapTargetSize.padded,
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
                    // 1.50 (B1a-05): misma rebaja que las
                    // celdas del mes — una sola cifra de 36
                    // por banda.
                    fontSize: 17,
                    fontWeight: FontWeight.w700,
                    color: AppColores.naranja)),
            // 1.50 (B10c-02): el chevron solo se pinta si
            // la fila NAVEGA — en el estado sin-leer
            // (alTocar null) prometía un destino que no
            // existe.
            if (alTocar != null) ...[
              const SizedBox(width: AppEspacio.xs),
              const Icon(Icons.chevron_right_rounded,
                  size: 20, color: AppColores.fantasmaBarra),
            ],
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
                    // 1.50 (B10c-04): el SIGNO crece a 20 —
                    // el área ya era 48×48 (padding lg +
                    // icono), pero un glifo de 16 dentro de
                    // un blanco de 48 se leía como adorno,
                    // no como el descarte que es; su InkWell
                    // propio (con su Semantics y su tooltip)
                    // sigue ganando al InkWell exterior que
                    // navega: dos intenciones, dos blancos
                    // separados.
                    padding: EdgeInsets.all(AppEspacio.lg),
                    child: Icon(Icons.close_rounded,
                        size: 20,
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
      case 'cerrado_local':
        // 1.48 (F2H-03): «Cerrado ✓» lleva su hora como
        // el abierto — la hora de cierre del registro,
        // cuando consta.
        final horaCi = horaCorta('${t['hora_cierre'] ?? ''}');
        final conHora = horaCi.isNotEmpty ? ' $horaCi' : '';
        return estado == 'cerrado_sincronizado'
            ? ('Cerrado ✓$conHora$sufijoInc', AppColores.exito)
            : ('Cerrado ⏳$conHora$sufijoInc', AppColores.alerta);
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
          // 1.48 (F3H-09): contorno EXPLÍCITO sobre el
          // grafito — el estilo del tema lo dejaba oscuro
          // sobre oscuro en Modo Sol.
          style: OutlinedButton.styleFrom(
            foregroundColor: Colors.white,
            side: const BorderSide(color: AppColores.fantasmaBarra),
          ),
          onPressed: procesando ? null : _cierreRapido,
        );
      default:
        return null;
    }
  }

  /// v1.3.3: sección "Turnos pendientes" (auditoría ChatGPT #2).
  /// Turnos abiertos de fecha/franja anteriores sin resolver.
  /// 1.48 (F3H-09): la ventana de turnos sin cerrar con
  /// la lista COMPLETA y las fechas formateadas (fuera
  /// la fecha ISO cruda).
  Future<void> _mostrarTurnosSinCerrar() async {
    await showDialog<void>(
      context: context,
      builder: (ctx) => DialogoApp(
        titulo: 'Turnos sin cerrar',
        iconoTitulo: Icons.warning_amber_rounded,
        contenido: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (final t in _turnosPendientes)
              Padding(
                padding: const EdgeInsets.only(bottom: AppEspacio.sm),
                child: Text(
                    '• ${fechaAbsoluta(DateTime.tryParse('${t['fecha_turno']}'))} '
                    '· turno de ${_nombreTurno('${t['turno']}')} '
                    '· abierto ${horaCorta('${t['hora_apertura']}')}',
                    style: AppTexto.cuerpo),
              ),
            const SizedBox(height: AppEspacio.sm),
            const Text(
              'Se marcarán como «no cerrado» al abrir el turno actual.',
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

  Widget _turnosPendientesCard() {
    final pend = _turnosPendientes;
    if (pend.isEmpty) return const SizedBox.shrink();
    return InkWell(
      borderRadius: BorderRadius.circular(AppRadio.md),
      onTap: _mostrarTurnosSinCerrar,
      child: Container(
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
                  '• ${fechaAbsoluta(DateTime.tryParse('${t['fecha_turno']}'))} '
                  '· ${_nombreTurno('${t['turno']}')} '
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
    // 1.44 (GES-03): la bandera se pone ANTES del await del
    // permiso — antes un doble toque durante la comprobación
    // entraba dos veces (hub_turnos.dart ya lo hacía bien).
    setState(() => _procesandoTurno = true);
    // 1.24 Bloque 3: abrir turno cuelga de can_gestionar_turnos.
    if (!await permisoOperativoOkConRefresco(
        context, () => PermisosEntrenador().canGestionarTurnos, 'gestionar turnos')) {
      if (mounted) setState(() => _procesandoTurno = false);
      return;
    }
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
    // 1.44 (GES-03): también aquí la bandera va antes del
    // await del permiso.
    setState(() => _procesandoTurno = true);
    // 1.25 cierre (autoauditoría ronda 2): el cierre
    // rápido exige la misma compuerta que _abrirTurno
    // (can_gestionar_turnos); antes entraba directo.
    if (!await permisoOperativoOkConRefresco(
        context, () => PermisosEntrenador().canGestionarTurnos, 'gestionar turnos')) {
      if (mounted) setState(() => _procesandoTurno = false);
      return;
    }
    // Seguridad del diálogo "Sincronizando": solo se cierra si somos
    // nosotros quienes lo abrimos (auditoría ChatGPT: otros riesgos).
    var dialogoSyncAbierto = false;
    // 1.49 (A7a-19): la RUTA PROPIA del diálogo de sync,
    // capturada en su builder. cerrarDialogoSync ya no
    // hace pop a ciegas sobre el contexto de la pantalla:
    // si encima se montó el PIN o el diálogo de
    // suspensión, el pop cerraba ESA ruta y el diálogo
    // no-cancelable quedaba atrapado con la bandera ya
    // limpia. Ahora: si nuestra ruta es la actual se hace
    // pop; si quedó debajo, se retira SOLO ella
    // (removeRoute) sin tocar las de encima.
    Route<dynamic>? rutaDialogoSync;
    void cerrarDialogoSync() {
      if (!dialogoSyncAbierto) return;
      dialogoSyncAbierto = false;
      if (!mounted) return;
      final ruta = rutaDialogoSync;
      rutaDialogoSync = null;
      try {
        if (ruta != null && ruta.isCurrent) {
          Navigator.of(context).pop();
        } else if (ruta != null) {
          Navigator.of(context).removeRoute(ruta);
        } else if (Navigator.canPop(context)) {
          Navigator.of(context).pop();
        }
      } catch (_) {}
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
            builder: (ctx) {
              // 1.49 (A7a-19): capturar la ruta propia en
              // el primer build del diálogo.
              rutaDialogoSync ??= ModalRoute.of(ctx);
              return DialogoApp(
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
              );
            },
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
                // 1.48 (F2H-01): la confirmación con riesgo
                // pesa como peligro, no como primario.
                BotonPeligro(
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
        // 20×20 T3 · S01-35: solo un estado de cierre
        // REAL se anuncia como cerrado — antes todo lo
        // que no era cerrado_sincronizado (incluido el
        // estado vacío) salía como «cerrado pendiente»,
        // afirmando un cierre que no consta.
        if (estado == 'cerrado_sincronizado') {
          mostrarSnack(context,
              conInc
                  ? 'Turno cerrado ✓ con incidencias ⚠️'
                  : 'Turno cerrado ✓',
              significado: SignificadoChip.exito);
        } else if (estado == 'cerrado_local') {
          mostrarSnack(context,
              'Turno cerrado ⏳ (pendiente de sincronizar)'
              '${conInc ? ' con incidencias ⚠️' : ''}',
              significado: SignificadoChip.exito);
        } else {
          AppLog.error('home', 'cerrar_turno_estado_raro',
              d: estado);
          mostrarSnack(context,
              'El cierre no se pudo confirmar '
              '(${estado.isEmpty ? 'sin estado' : estado}): '
              'revisa el turno antes de darlo por cerrado.',
              significado: SignificadoChip.alerta);
        }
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
  /// Un dato de la banda grafito (E3-G): la cifra en
  /// su color, el título y el detalle en la voz
  /// fantasma sobre marca — los tokens de superficie
  /// clara de su antecesor _datoFinanciero no se leen
  /// sobre el grafito.
  /// 1.48 (F3H-04): EL componente único de dato grafito —
  /// `rótulo → cifra → detalle` para las dos bandas. Un solo
  /// patrón interno sustituye a las gramáticas que convivían:
  /// misma secuencia de lectura, mismo inset en plano y en
  /// tocable, el chevron de puerta vive en la fila del rótulo
  /// y la microflecha de 12 dp desaparece. La variante
  /// sin-leer no navega: la construye quien llama pasando
  /// [alReintentar] sin [onTap] (zona propia de reintento).
  Widget _datoBanda(String titulo, String valor, Color color,
      {String? detalle, VoidCallback? alReintentar}) {
    return Padding(
      padding: const EdgeInsets.all(AppEspacio.sm),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(titulo,
              style: AppTexto.metadato
                  .copyWith(color: AppColores.fantasmaBarra)),
          Text(valor,
              style:
                  AppTexto.displayPequeno.copyWith(color: color)),
          if (detalle != null)
            Text(detalle,
                style: AppTexto.metadato
                    .copyWith(color: AppColores.fantasmaBarra)),
          if (alReintentar != null)
            TextButton(
              onPressed: alReintentar,
              style: TextButton.styleFrom(
                padding: EdgeInsets.zero,
                minimumSize: const Size(48, 48),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                alignment: Alignment.centerLeft,
              ),
              child: const Text('Reintentar'),
            ),
        ],
      ),
    );
  }

  /// Dato de la banda tocable (navega a su detalle): la
  /// misma gramática que el plano (F3H-04) — rótulo con su
  /// chevron de puerta a la derecha, cifra y detalle — sobre
  /// la superficie sutil de siempre.
  Widget _datoBandaTappable(String titulo, String valor,
      Color color, VoidCallback onTap,
      {String? detalle, Color? fondo}) {
    return InkWell(
      // GC-15: el radio de la onda = el de la
      // decoración (sm); con md la onda desbordaba.
      borderRadius: BorderRadius.circular(AppRadio.sm),
      onTap: onTap,
      child: Container(
        decoration: BoxDecoration(
          color: fondo ?? Colors.white.withValues(alpha: 0.06),
          borderRadius: BorderRadius.circular(AppRadio.sm),
        ),
        child: Stack(
          children: [
            Padding(
              padding: const EdgeInsets.only(right: AppEspacio.lg),
              child: _datoBanda(titulo, valor, color, detalle: detalle),
            ),
            const Positioned(
              top: AppEspacio.sm,
              right: AppEspacio.sm,
              child: Icon(Icons.chevron_right_rounded,
                  size: 18, color: AppColores.fantasmaBarra),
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
  // 1.49 (A7a-04): memoizado por contenido (patrón
  // D-17): la tira y la tarjeta lo piden varias veces
  // por build y cada llamada reconstruía las filas con
  // sus cierres de navegación.
  List<({IconData icono, String texto, int conteo, Color color, VoidCallback ir})>?
      _dfaCache;
  String _dfaClave = '';

  List<({IconData icono, String texto, int conteo, Color color, VoidCallback ir})>
      _datosFilasAtencion() {
    final clave = '$_vencen|$_atras|$_atras30|'
        '${_planesPendientes?.length}|$_cumpleHoy';
    if (_dfaCache == null || _dfaClave != clave) {
      _dfaClave = clave;
      _dfaCache = _calcularFilasAtencion();
    }
    return _dfaCache!;
  }

  List<({IconData icono, String texto, int conteo, Color color, VoidCallback ir})>
      _calcularFilasAtencion() {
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
    // E3 (C6-01): la fila «Incidencias» también sale: es
    // una fila de «Por Decidir» con el mismo conteo y el
    // mismo destino. El conteo sigue alimentando Por
    // Decidir y la insignia de urgencias de la barra.
    // 1.50 (B1a-03): los planes pedidos y el cumpleaños
    // salen de la tira segmentada a sus filas finas propias
    // (_filasFinasAtencion): la tira queda solo para las
    // urgencias de clientes. No se reabre la zonificación
    // F3H-05 del bloque.
    return filas;
  }

  /// 1.50 (B1a-03): las filas FINAS de atención — planes
  /// pedidos y cumpleaños — fuera de la tira segmentada.
  /// Mismos destinos y mismas condiciones de siempre:
  /// planes solo con foto verificada y al menos una
  /// pendiente; cumpleaños solo si hoy hay alguno (se
  /// nombra, neutro: no cuenta como espera).
  List<({IconData icono, String texto, int conteo, Color color, VoidCallback ir})>
      _filasFinasAtencion() {
    final filas = <({IconData icono, String texto, int conteo, Color color, VoidCallback ir})>[];
    // 1.42 · PLANES-INICIO: solo con foto verificada y al
    // menos una pendiente (sin foto no se pinta: no se
    // afirma un cero no leído).
    if (hayPlanesPendientes(_planesPendientes)) {
      filas.add((icono: Icons.restaurant_menu_rounded,
          texto: 'Planes nutricionales pedidos',
          conteo: _planesPendientes!.length,
          color: AppColores.exito,
          ir: () => _ir(const PlanesPendientesScreen())));
    }
    if (_cumpleHoy > 0) {
      filas.add((icono: Icons.cake_rounded,
          texto: 'Cumpleaños', conteo: _cumpleHoy, color: AppColores.info,
          ir: () => _ir(const CumpleanosScreen())));
    }
    return filas;
  }

  /// 1.50 (B1a-03): una fila fina de atención (icono +
  /// texto + conteo + chevron), la forma que reciben los
  /// planes pedidos y el cumpleaños fuera de la tira.
  Widget _filaFinaAtencion(
      ({IconData icono, String texto, int conteo, Color color, VoidCallback ir}) f) {
    return InkWell(
      onTap: f.ir,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: AppEspacio.sm),
        child: Row(
          children: [
            Icon(f.icono, size: 20, color: f.color),
            const SizedBox(width: 8),
            Expanded(child: Text(f.texto, style: AppTexto.cuerpo)),
            ContadorBadge(numero: f.conteo),
            const SizedBox(width: 4),
            Icon(Icons.chevron_right_rounded,
                size: 20, color: AppColores.textoSecundario(context)),
          ],
        ),
      ),
    );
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
  /// 1.48 (F3H-05 · F2H-12): con 5 alertas la tira pasa a
  /// RETÍCULA declarada 3+2 (la tercera celda de la segunda
  /// fila queda vacía: las posiciones no bailan); con otro
  /// conteo, la fila única de siempre. Alto fijo por fila
  /// y cada segmento pinta POR FIN el icono que su modelo
  /// ya calcula.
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
    Widget filaDe(List<int> idx) {
      // 1.50 (B1a-07): los índices negativos ya NO pintan
      // celda fantasma (un Expanded vacío con su divisor,
      // que dejaba un hueco con filetes en la segunda fila):
      // la celda ausente simplemente no existe y los
      // segmentos reales se reparten la fila.
      final reales = [for (final i in idx) if (i >= 0) i];
      return SizedBox(
        height: 92,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (var k = 0; k < reales.length; k++) ...[
              if (k > 0)
                Container(width: 1, color: AppColores.borde(context)),
              Expanded(child: _segmentoAlerta(filas[reales[k]])),
            ],
          ],
        ),
      );
    }

    if (filas.length == 5) {
      return Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          filaDe(const [0, 1, 2]),
          const Divider(height: 1),
          filaDe(const [3, 4]),
        ],
      );
    }
    return filaDe([for (var i = 0; i < filas.length; i++) i]);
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
            Icon(f.icono, size: 18, color: colorCifra),
            const SizedBox(height: 2),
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
  /// dueño es _bloqueAccion; el parámetro se conserva por
  /// compatibilidad de la pieza.)
  Widget _tiraAlertas({bool esDueno = false}) {
    final filas = _datosFilasAtencion();
    // 1.50 (B1a-03): las filas finas también viven en esta
    // tarjeta («Atención hoy» del entrenador).
    final finas = _filasFinasAtencion();
    final hayWhats = esDueno &&
        _bloquesHoy.contains('bandeja') &&
        _avisosPendientes > 0;
    final hayAvisoTurnos =
        esDueno && _turnosSinReporteVisibles.isNotEmpty;
    if (filas.isEmpty && finas.isEmpty && !hayWhats && !esDueno) {
      return const SizedBox.shrink();
    }
    return Padding(
      padding: const EdgeInsets.fromLTRB(
          AppEspacio.lg, AppEspacio.md, AppEspacio.lg, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (filas.isNotEmpty || finas.isNotEmpty || hayWhats)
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
                  // 1.50 (B1a-03): filas finas bajo la tira.
                  if (finas.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.symmetric(
                          horizontal: AppEspacio.lg),
                      child: Column(
                        children: [
                          for (var i = 0; i < finas.length; i++) ...[
                            if (i > 0) const Divider(height: 1),
                            _filaFinaAtencion(finas[i]),
                          ],
                        ],
                      ),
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
  /// comprueban en _bloqueAccion, que es quien las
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
  /// 1.50 (B1a-02): ¿hay urgencia REAL para el intercambio
  /// de secciones del Mostrador? La misma fórmula del
  /// titular de «Te espera» (gruposTitularTeEspera) sobre
  /// el estado vivo, con la misma compuerta de alertas
  /// que aplica _bloqueAccion.
  bool get _hayUrgenciaRealMostrador {
    final muestraAlertas = _bloquesHoy.contains('alertas');
    final g = gruposTitularTeEspera(
      bandejaAccion: _bandejaConteoAccion,
      buzon: (_buzon.verificado && _buzon.hay) ? _buzon.total : 0,
      planes: muestraAlertas && hayPlanesPendientes(_planesPendientes)
          ? _planesPendientes!.length
          : 0,
      vencenHoy: muestraAlertas ? _vencen : 0,
      atrasados: muestraAlertas ? _atras : 0,
      reportesPlus: _atencion.sinVerificar ? 0 : _atencion.reportesPlus,
    );
    return g.porDecidir + g.vencenOAtrasados > 0;
  }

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
        _filasFinasAtencion().isNotEmpty ||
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
  /// 1.41 (pieza 6): ese conteo se corrige — ver
  /// conteoTitularEspera: fuera los avisos de WhatsApp
  /// y las alertas de catálogo (automáticos e
  /// informativos); dentro, vencen hoy y cumpleaños,
  /// que sí exigen al dueño y antes ni entraban.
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
    // 1.50 (B1a-03): las filas finas (planes y cumpleaños)
    // también sostienen el bloque y se pintan bajo la tira.
    final finas = muestraAlertas
        ? _filasFinasAtencion()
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
      // 1.41 (pieza 6): el total de ACCIÓN de la
      // bandeja (sin las alertas de catálogo) es el
      // que suma el titular «N cosas te esperan».
      alCambiarConteoAccion: (n) {
        if (mounted && n != _bandejaConteoAccion) {
          setState(() => _bandejaConteoAccion = n);
        }
      },
    );
    final hayBuzon = _buzon.verificado && _buzon.hay;
    final hayMano = _bandejaTiene ||
        filas.isNotEmpty ||
        finas.isNotEmpty ||
        hayWhats ||
        // 1.50 (B1a-04): un reporte Plus esperando sostiene
        // el bloque: su conteo vive en el titular.
        (!_atencion.sinVerificar && _atencion.reportesPlus > 0);
    // 1.48 (F3H-05): el aviso de turnos sin reporte vive
    // DENTRO de «Te espera», así que también sostiene el
    // bloque por sí solo.
    final hayTurnosSinReporte = _turnosSinReporteVisibles.isNotEmpty;
    final hayBloque = hayMano || hayBuzon || hayTurnosSinReporte;
    // 1.41 (pieza 6): el titular cuenta SOLO lo que
    // exige la mano del dueño — decisiones de la
    // bandeja sin el catálogo, Buzón, vencen hoy y
    // cumpleaños. Los avisos de WhatsApp (el sistema
    // los envía solo) y las alertas de catálogo quedan
    // dentro del panel, en su fila, sin inflar el
    // número; si nada lo necesita, el titular no
    // grita ningún número.
    // 1.48 (F3H-05 · X-8): el titular pasa a FÓRMULA en
    // dos grupos nombrados — «N por decidir · M vencen o
    // atrasados» — donde por decidir = Por Decidir + Buzón
    // + planes pedidos (F2H-13: entran por fin) y el
    // cumpleaños se nombra en su segmento, neutro, sin
    // contar como espera. Los turnos sin reporte NO suman
    // (son descartables e informativos: fuera el «72»
    // inflado de la 1.41-6 por la otra puerta).
    final gruposTitular = gruposTitularTeEspera(
      bandejaAccion: _bandejaConteoAccion,
      buzon: hayBuzon ? _buzon.total : 0,
      planes: muestraAlertas && hayPlanesPendientes(_planesPendientes)
          ? _planesPendientes!.length
          : 0,
      vencenHoy: muestraAlertas ? _vencen : 0,
      atrasados: muestraAlertas ? _atras : 0,
      // 1.50 (B1a-04): reportes Plus a «Te espera» — solo
      // con lectura verificada (sin verificar no se afirma
      // un conteo: la señal lo nombra en su banner).
      reportesPlus: _atencion.sinVerificar ? 0 : _atencion.reportesPlus,
    );
    final textoTitular = [
      if (gruposTitular.porDecidir > 0)
        '${gruposTitular.porDecidir} por decidir',
      if (gruposTitular.vencenOAtrasados > 0)
        '${gruposTitular.vencenOAtrasados} vencen o atrasados',
    ].join(' · ');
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
                        if (textoTitular.isNotEmpty)
                          Text(
                            textoTitular,
                            style: AppTexto.titulo.copyWith(
                                fontWeight: FontWeight.w800),
                          ),
                        // --- Zona Por Decidir (la mano) ---
                        if (_bandejaTiene) ...[
                          const SizedBox(
                              height: AppEspacio.md),
                          if (hayBuzon)
                            _rotuloZonaAccion('Por decidir'),
                          bandeja,
                        ] else
                          bandeja,
                        // --- Zona del Buzón (como dato) ---
                        if (hayBuzon) ...[
                          const SizedBox(
                              height: AppEspacio.md),
                          const Divider(height: 1),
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
                        // --- Turnos sin reporte (F2H-15):
                        // fila DENTRO de la tarjeta, con el
                        // tratamiento común de avisos de
                        // turno, no tarjeta suelta debajo.
                        if (hayTurnosSinReporte) ...[
                          const SizedBox(
                              height: AppEspacio.md),
                          _avisoTurnosSinReporte(),
                        ],
                        // --- Tira de clientes ---
                        if (filas.isNotEmpty) ...[
                          const SizedBox(
                              height: AppEspacio.md),
                          _tiraSegmentadaAlertas(filas),
                        ],
                        // --- Filas finas (B1a-03): planes
                        // pedidos y cumpleaños, fuera de la tira.
                        if (finas.isNotEmpty) ...[
                          const SizedBox(
                              height: AppEspacio.md),
                          for (var i = 0; i < finas.length; i++) ...[
                            if (i > 0) const Divider(height: 1),
                            _filaFinaAtencion(finas[i]),
                          ],
                        ],
                        // --- WhatsApp cierra: es el canal
                        // con el que se actúa sobre lo que
                        // la tira acaba de enseñar.
                        if (hayWhats) ...[
                          if (filas.isNotEmpty)
                            const Divider(height: 1),
                          _filaBandejaWhatsapp(),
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
      ],
    );
  }



  




}

/// La vista del Mostrador del DUEÑO. Recibe las
/// secciones ya construidas y solo las ordena.
/// 1.41 (pieza 5, veredicto de campo de Jc
/// 2026-11-30): el orden vigente es (1) DINERO: la
/// banda grafito con las cifras de hoy y el pie del
/// mes, que ABRE la pantalla; (2) ACCIÓN («Te
/// espera»): Buzón y «Por Decidir» en una superficie
/// clara con filete naranja; (3) PUERTAS: la rejilla
/// 2×2 con cada destino una sola vez. Sin rótulos
/// numerados. (Historia: E3-G ordenó en la 1.40
/// «primero la mano, después el dinero» — dirección
/// G-A aprobada por Jc el 2026-11-26 — y Jc la
/// revirtió en campo el 2026-11-30 sobre su captura
/// del Mostrador: el dinero primero.) Las secciones
/// entran en cascada (fundación de D1) con sus
/// ValueKey estables.
// 1.49 (A7a-09): ya no es un widget — nadie lo monta
// (su único uso es construirlo, llamar .secciones() y
// descartarlo; el build() que devolvía
// Column(children: secciones()) nunca se ejecutaba).
// Queda como portador de datos con su constructor de
// siempre y su método secciones().
class _VistaHoyDueno {
  final Set<String> bloquesHoy;
  // E3-G (G-A): la banda de dinero (las antiguas Zona
  // 1 y Zona 3 fundidas en una sola superficie
  // grafito). Null cuando no tiene NADA que enseñar
  // (ni cifras de hoy ni filas del mes): la sección no
  // existe, como mandaba C4-02/DES-PR-05.
  final Widget? dinero;
  // E3-G (G-A): el Buzón ya no es un slot propio — es
  // la zona baja del bloque Acción fundido ([accion]).
  final Widget accion;
  // 1.39 (Argón M1-08): la Zona 2 pinta algo visible; si
  // no, su slot no reserva el aire superior (la bandeja
  // sigue montada e invisible dentro: es quien reporta
  // cuando aparece algo).
  final bool accionVisible;
  // 1.42 (INV-INICIO · §3): la tarjeta «Invitados · App
  // Plus», tercera en la pila. Null hasta que el segundo
  // pase del dueño trae su primera foto.
  final Widget? invitados;
  // E3-G (G-A): la rejilla de puertas, siempre
  // visible cerrando la pila. No la gobierna
  // ningún bloque: es puerta permanente, como el
  // cierre.
  final Widget puertas;
  final VoidCallback onPersonalizar;
  // 1.39 (Hydrogen H-04, adjudicado): ¿la bandeja «Por
  // Decidir» tiene contenido? El texto de vacío de la
  // estación solo puede afirmar «sigue visible arriba»
  // si de verdad está pintada; sin contenido, la bandeja
  // va montada e invisible y lo honesto es «sigue
  // activa».
  final bool porDecidirTiene;
  // 1.50 (B1a-02): hay urgencia REAL que atender (la
  // fórmula del titular de «Te espera» da algo): solo
  // entonces Acción sube sobre el dinero. En día limpio
  // es false y el orden de campo (dinero primero) no
  // se toca.
  final bool urgenciaReal;

  const _VistaHoyDueno({
    required this.bloquesHoy,
    required this.dinero,
    required this.accion,
    required this.accionVisible,
    required this.invitados,
    required this.puertas,
    required this.onPersonalizar,
    required this.porDecidirTiene,
    this.urgenciaReal = false,
  });

  List<Widget> secciones() {
    // 1.41 (pieza 5, veredicto de campo de Jc
    // 2026-11-30): EL DINERO abre la pantalla y «Te
    // espera» va después — se deroga en este punto el
    // orden G-A de la 1.40 («primero la mano, después
    // el dinero»), que Jc revirtió sobre su propia
    // captura del Mostrador. Las puertas siguen
    // cerrando la pila.
    final hayDinero = dinero != null && bloquesHoy.contains('finanzas');
    // 1.48 (F3H-08 · F2H-17): la cascada numera solo los
    // bloques realmente pintados, en su orden de pintura.
    var nCascada = 0;
    int sigCascada() => nCascada++;
    // 1.50 (B1a-02): intercambio CONDICIONADO — con
    // urgencia real y bloque de acción visible, Acción
    // abre y el dinero va segundo; en día limpio, el
    // orden de campo de Jc (dinero primero) queda intacto.
    final intercambia = urgenciaReal && accionVisible && hayDinero;
    Widget slotDinero() => KeyedSubtree(
          key: const ValueKey('hoy-finanzas'),
          child: ItemCascada(
            indice: sigCascada(),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(
                  AppEspacio.lg, AppEspacio.md, AppEspacio.lg, 0),
              child: dinero!,
            ),
          ),
        );
    Widget slotAccion() => KeyedSubtree(
          key: const ValueKey('hoy-accion'),
          child: ItemCascada(
            indice: sigCascada(),
            child: Padding(
              // 1.39 (Argón M1-08) + N141-03-04: sin nada
              // visible, el aire superior es 0.
              padding: EdgeInsets.fromLTRB(AppEspacio.lg,
                  accionVisible ? AppEspacio.md : 0,
                  AppEspacio.lg, 0),
              child: accion,
            ),
          ),
        );
    return [
      // La banda grafito con las cifras de hoy y el
      // pie del mes (las antiguas Zona 1 y Zona 3
      // fundidas) abre la pantalla en día limpio. El bloque
      // 'finanzas' de la personalización gobierna la
      // banda entera, como gobernaba ambas zonas.
      // E3-G (G-A): el bloque ACCIÓN — lo que exige la
      // mano, con su forma de «pendiente» (superficie
      // clara con filete naranja). La bandeja «Por
      // Decidir» y el Buzón viven fundidos dentro.
      if (intercambia) slotAccion(),
      if (hayDinero) slotDinero(),
      if (!intercambia) slotAccion(),
      // 1.42 (INV-INICIO · §3): la tarjeta «Invitados ·
      // App Plus», tercera — entre la Acción y las
      // Puertas, visible sin bajar en un día normal.
      if (invitados != null)
        KeyedSubtree(
          key: const ValueKey('hoy-invitados'),
          child: ItemCascada(
            indice: sigCascada(),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(
                  AppEspacio.lg, AppEspacio.md, AppEspacio.lg, 0),
              child: invitados!,
            ),
          ),
        ),
      // 1.48 (F2H-16 · mapa §2.3-7): la estación vacía se
      // anuncia ANTES de las puertas, en tarjeta, con el
      // botón «Personalizar mi día» en el cuerpo y el
      // texto que declara que los accesos quedan debajo.
      if (bloquesHoy.isEmpty)
        _slotEstacionVacia(
          indice: sigCascada(),
          texto: porDecidirTiene
              ? 'Ocultaste todos los bloques de tu día. '
                  '«Por Decidir» sigue visible arriba y '
                  'los accesos quedan debajo.'
              : 'Ocultaste todos los bloques de tu día. '
                  '«Por Decidir» sigue activa: se '
                  'mostrará en cuanto haya algo que '
                  'decidir. Los accesos quedan debajo.',
          onPersonalizar: onPersonalizar,
        ),
      // E3-G (G-A): la rejilla de puertas cierra la pila —
      // visible sin bajar en un día normal, con cada
      // destino una sola vez.
      KeyedSubtree(
        key: const ValueKey('hoy-puertas-slot'),
        child: ItemCascada(
          indice: sigCascada(),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(
                AppEspacio.lg, AppEspacio.md, AppEspacio.lg, 0),
            child: puertas,
          ),
        ),
      ),
      // 1.35 (campo nº 5): el aire inferior baja de 96 a
      // un respiro mínimo — el Dock ya no es un FAB que
      // tape el final; los 96 dp eran espacio muerto.
      const SizedBox(key: ValueKey('hoy-aire'), height: 24),
    ];
  }

}

/// 1.49 (A7a-12): el slot de la estación vacía, UNA
/// sola construcción para las dos vistas de Hoy — cada
/// vista lo copiaba entero (KeyedSubtree + cascada +
/// tarjeta + botón) cambiando solo el texto.
Widget _slotEstacionVacia({
  required int indice,
  required String texto,
  required VoidCallback onPersonalizar,
}) {
  return KeyedSubtree(
    key: const ValueKey('hoy-vacio'),
    child: ItemCascada(
      indice: indice,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(
            AppEspacio.lg, AppEspacio.md, AppEspacio.lg, 0),
        child: Tarjeta(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(texto,
                  textAlign: TextAlign.center,
                  style: AppTexto.secundario),
              const SizedBox(height: AppEspacio.md),
              BotonPrimario(
                texto: 'Personalizar mi día',
                onPressed: onPersonalizar,
              ),
            ],
          ),
        ),
      ),
    ),
  );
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
// 1.49 (A7a-09): ídem la del dueño — portador de datos
// + secciones(context), sin build() muerto.
class _VistaHoyEntrenador {
  final Set<String> bloquesHoy;
  // E3-G (G-A): la banda de dinero del entrenador
  // («Mi Turno Hoy» sobre grafito). Null cuando no
  // tiene nada que enseñar (en cero y sin nada que
  // atender): la sección no existe (136-1082).
  final Widget? banda;
  final Widget alertas;
  // E3-G (G-A): la rejilla de puertas, siempre
  // visible tras la banda del turno (o tras el estado
  // cero honesto).
  final Widget puertas;
  final VoidCallback onPersonalizar;
  // 1.37 (HOME-D12): la puerta a Turnos del estado cero.
  // 1.39: la conservaba el Par Operativo; E3-G: la
  // rejilla de puertas (su celda
  // «Turnos de hoy»); el parámetro queda por si la
  // vista vuelve a necesitar la puerta suelta.
  final VoidCallback onTurnosHoy;

  const _VistaHoyEntrenador({
    required this.bloquesHoy,
    required this.banda,
    required this.alertas,
    required this.puertas,
    required this.onPersonalizar,
    required this.onTurnosHoy,
  });

  // INTEGRACIÓN 1.48 R2 (corrección mínima): F3H-09 usa
  // AppColores.exitoTexto(context) dentro de secciones()
  // (línea «Mostrador al día» del entrenador), pero el
  // método no recibía BuildContext — error de compilación
  // undefined_identifier en la rama E-PRINCIPAL misma.
  // Se pasa el context desde build, sin tocar la pintura.
  List<Widget> secciones(BuildContext context) {
    // 1.48 (F3H-08 · F2H-17): la cascada numera solo los
    // bloques realmente pintados, en su orden de pintura.
    var nCascada = 0;
    int sigCascada() => nCascada++;
    return [
      // 1.49 (F3H-09 · reversión X-3 autorizada por Jc
      // 2026-12-10 «como mejor quede»): la banda «Mi
      // turno hoy» es el PRIMER bloque del rol del
      // entrenador y «Atención hoy» baja al segundo —
      // el entrenador resuelve primero su pregunta del
      // día (estado del turno y cuánto entrega). La
      // forma en cero del slot (banda null) ocupa el
      // mismo primer puesto: la posición del slot de
      // finanzas no depende de que haya banda.
      // Su tarjeta de turno y dinero (cobrado hoy, su
      // pendiente a entregar, pagaron el mes, su base).
      // 1.36 (136-1082): con finanzas en null (tarjeta
      // en cero, sin nada que atender) la sección no
      // existe, ni siquiera como hueco.
      if (banda != null && bloquesHoy.contains('finanzas'))
        KeyedSubtree(
          key: const ValueKey('hoy-finanzas'),
          child: ItemCascada(
            indice: sigCascada(),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(
                  AppEspacio.lg, AppEspacio.md, AppEspacio.lg, 0),
              child: banda!,
            ),
          ),
        ),
      // 1.37 (HOME-D12 · E12): estado cero HONESTO del
      // entrenador — con bloques visibles pero todo en
      // cero, Hoy ya no abre en un lienzo vacío: un
      // mensaje mínimo que dice el cero. 1.39: el botón
      // «Turnos de hoy» que vivía dentro de esta tarjeta
      // sale: la puerta vive ahora en la rejilla de
      // puertas de justo debajo (siempre presente,
      // también con la banda de turno montada) — una
      // sola puerta, no dos al mismo destino.
      if (banda == null && bloquesHoy.contains('finanzas'))
        KeyedSubtree(
          key: const ValueKey('hoy-entrenador-cero'),
          child: ItemCascada(
            indice: sigCascada(),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(
                  AppEspacio.lg, AppEspacio.md, AppEspacio.lg, 0),
              // 1.48 (F2H-16): el cero verificado se dice
              // con el MISMO patrón que el dueño — la línea
              // sobria «Mostrador al día», sin tarjeta.
              child: Padding(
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
            ),
          ),
        ),
      // «Atención hoy» del entrenador: SEGUNDO bloque
      // del rol desde la 1.49 (F3H-09) — la tira de
      // alertas con sus vencimientos (la propia tira ya
      // ordena por rol al construirse en HomeScreen).
      if (bloquesHoy.contains('alertas'))
        KeyedSubtree(
          key: const ValueKey('hoy-alertas'),
          child: ItemCascada(indice: sigCascada(), child: alertas),
        ),
      // 1.48 (F2H-16 · mapa §2.4-5): la estación vacía,
      // la misma tarjeta común del dueño, ANTES de las
      // puertas.
      if (bloquesHoy.isEmpty)
        _slotEstacionVacia(
          indice: sigCascada(),
          texto: 'Ocultaste todos los bloques de tu día. '
              'Los accesos quedan debajo.',
          onPersonalizar: onPersonalizar,
        ),
      // E3-G (G-A): la rejilla de puertas del
      // entrenador, tras su banda (o tras el estado
      // cero).
      KeyedSubtree(
        key: const ValueKey('hoy-puertas-slot'),
        child: ItemCascada(
          indice: sigCascada(),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(
                AppEspacio.lg, AppEspacio.md, AppEspacio.lg, 0),
            child: puertas,
          ),
        ),
      ),
      // 1.35 (campo nº 5): el aire inferior baja de 96 a
      // un respiro mínimo, como en la vista del dueño.
      const SizedBox(key: ValueKey('hoy-aire'), height: 24),
    ];
  }

}



/// 1.41 (pieza 6, PURO): el titular «N cosas te
/// esperan» del bloque «Te espera» — cuenta SOLO lo
/// que exige la mano del dueño: las decisiones de la
/// bandeja sin las alertas de catálogo ([bandejaAccion],
/// el canal alCambiarConteoAccion), las partes del
/// Buzón ([buzon]) y, cuando la tira de alertas está
/// visible, los que vencen hoy y los cumpleaños de
/// hoy. Los avisos de WhatsApp NO suman (el sistema
/// los envía solo cada mañana: no esperan a nadie) y
/// las alertas de catálogo tampoco (informativas:
/// viven en su fila dentro del panel). El «72» de la
/// captura de Jc (16 de catálogo + 56 de WhatsApp)
/// con esta fórmula habría sido 0: nada de eso le
/// esperaba a él.
/// 1.48 (F3H-05 · X-8, PURO): la fórmula del titular de
/// «Te espera» en dos grupos nombrados. *Por decidir* =
/// decisiones de la bandeja (sin catálogo) + Buzón +
/// planes pedidos — lo que exige la mano o mueve dinero.
/// *Vencen o atrasados* = vencen hoy + atrasados de la
/// tira visible. El cumpleaños NO entra (se nombra en su
/// segmento, neutro) y los turnos sin reporte tampoco
/// (descartables e informativos).
({int porDecidir, int vencenOAtrasados}) gruposTitularTeEspera({
  required int bandejaAccion,
  required int buzon,
  required int planes,
  required int vencenHoy,
  required int atrasados,
  // 1.50 (B1a-04): los reportes Plus pendientes entran en
  // «Te espera» — son una persona esperando la mano del
  // dueño y antes solo vivían en la insignia de la barra
  // (urgenciasHome), así que los contadores no cuadraban.
  int reportesPlus = 0,
}) {
  return (
    porDecidir: bandejaAccion + buzon + planes + reportesPlus,
    vencenOAtrasados: vencenHoy + atrasados,
  );
}

// 1.50 (B1a-04): conteoTitularEspera (la fórmula vieja de
// la 1.41-6, con el cumpleaños sumando) quedó sin ningún
// llamador vivo cuando F3H-05 pasó el titular a
// gruposTitularTeEspera: fuera. Los contadores de urgencia
// de la portada quedan en dos voces nombradas y una sola
// fórmula por voz: la insignia de la barra (urgenciasHome,
// agregado de cáscara) y el titular de «Te espera»
// (gruposTitularTeEspera), y AMBAS incluyen ya los
// reportes Plus.

/// 1.41 (pieza 7, PURO): las filas de la zona de
/// recogidas del panel «El dinero» — cruza el roster
/// de la recogida (nombre + «en mano» CUP, el
/// pendiente neto C1 del selector) con su «en mano»
/// USD y su «recogido sin aplicar» de cada moneda, y
/// deja SOLO a quien tiene alguna cifra (> 0,01):
/// las filas en cero no aparecen (regla de la casa).
List<
    ({
      int telegramId,
      String nombre,
      double enManoCup,
      double enManoUsd,
      double sinAplicarCup,
      double sinAplicarUsd
    })> filasRecogidasPanel({
  required List<({int telegramId, String nombre, double pendiente})>
      opciones,
  required Map<int, double> pendienteUsdPorTid,
  required Map<int, double> sinAplicarCup,
  required Map<int, double> sinAplicarUsd,
}) {
  final out = <
      ({
        int telegramId,
        String nombre,
        double enManoCup,
        double enManoUsd,
        double sinAplicarCup,
        double sinAplicarUsd
      })>[];
  for (final o in opciones) {
    final f = (
      telegramId: o.telegramId,
      nombre: o.nombre,
      enManoCup: o.pendiente,
      enManoUsd: pendienteUsdPorTid[o.telegramId] ?? 0,
      sinAplicarCup: sinAplicarCup[o.telegramId] ?? 0,
      sinAplicarUsd: sinAplicarUsd[o.telegramId] ?? 0,
    );
    if (f.enManoCup > 0.01 ||
        f.enManoUsd > 0.01 ||
        f.sinAplicarCup > 0.01 ||
        f.sinAplicarUsd > 0.01) {
      out.add(f);
    }
  }
  return out;
}

/// 1.41 (N141-03-01, PURO): los telegramId presentes en
/// los mapas de «recogido sin aplicar» que NO están en
/// el roster de opciones del panel — el entrenador
/// bloqueado o de baja cuyo exceso sigue vivo en el
/// libro C1. Sin estas claves convertidas en filas
/// huérfanas, [filasRecogidasPanel] las descarta en
/// silencio (cruza solo el roster) y el dinero sale
/// también del «Total recogido sin aplicar».
List<int> tidsSinAplicarFueraDeRoster({
  required Iterable<int> enRoster,
  required Map<int, double> sinAplicarCup,
  required Map<int, double> sinAplicarUsd,
}) {
  final roster = enRoster.toSet();
  final out = <int>[];
  for (final t in {...sinAplicarCup.keys, ...sinAplicarUsd.keys}) {
    if (roster.contains(t)) continue;
    // 20×20 T2 · S01-55: el huérfano sin importe vivo en
    // ninguna moneda (≤0,01, el mismo umbral que usa
    // filasRecogidasPanel) no nace como fila: sería una
    // fila de dinero en cero.
    if ((sinAplicarCup[t] ?? 0) > 0.01 ||
        (sinAplicarUsd[t] ?? 0) > 0.01) {
      out.add(t);
    }
  }
  return out;
}

/// 1.41 (pieza 2, PURO): parte la línea de contexto
/// compuesta («sábado 14 de noviembre · Turno de
/// Duany hasta las 12:00») en sus dos voces para
/// pintarlas en dos líneas: la fecha en la primera y
/// el turno en la segunda. Sin separador, todo es
/// fecha y el turno queda vacío (la línea compuesta
/// de la casa siempre trae separador: son sus únicas
/// formas — con turno, sin turno abierto o sin
/// nombre).
({String fecha, String turno}) partirLineaContexto(String linea) {
  final i = linea.indexOf(' · ');
  if (i < 0) return (fecha: linea, turno: '');
  return (
    fecha: linea.substring(0, i),
    turno: linea.substring(i + 3),
  );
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
        BotonPrimario(
            texto: 'Guardar',
            expandido: false,
            onPressed: () => Navigator.pop(context, _sel)),
      ],
    );
  }
}



