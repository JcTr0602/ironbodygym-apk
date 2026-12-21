/// 1.32 «Mostrador Táctico» — Pilar 4 · NEGOCIO (dueño) /
/// MI CAJA (entrenador).
///
/// Dueño: Caja · Nómina y Mes · Equipo · App y Reglas.
/// Entrenador: A Entregar · Mi Nómina · Mis Turnos.
///
/// - Caja: el botón ÚNICO «Liquidar Arqueo» por entrenador
///   con pendiente (hoja de conteo con pad empotrado y
///   confirmación por deslizamiento sobre la liquidación
///   canónica) — la dualidad ArqueoScreen/ArqueoEntregaScreen
///   queda retirada del marco (S-5); el Arqueo queda enlazado
///   como detalle, historial y expedientes, que es su papel
///   desde la 1.22 (ver hoja_liquidar.dart). Debajo, los
///   enlaces de caja de siempre.
/// - Nómina y Mes / Mi Nómina: las pantallas de siempre
///   embebidas, leyendo la foto sellada — el cálculo NO se
///   retoca en esta oleada.
/// - Equipo: turnos y el Horario G-48 (visible para dueño y
///   entrenador; editable SOLO dueño — la guarda vive dentro
///   de HorarioGym, que ignora la edición si no es dueño).
/// - Mis Turnos (entrenador): su turno y el horario en solo
///   lectura efectiva (la misma guarda).
/// - App y Reglas: el índice de destinos del Admin vigente.
///   Desde la Fase 3 de la Oleada 2, Anuncios y Avisos son
///   UNA sola entrada «Comunicados» (el Publicador
///   Unificado G-63+G-64: una pantalla, un selector). Las
///   exportaciones y los montos que aún viven atados al
///   estado del Panel quedan en la entrada «Panel clásico»
///   al final (enlace hondo honesto, no una copia).
library;

import 'package:flutter/material.dart';

import '../version_app.dart';
import '../carga_honesta.dart';
import '../sis_admin.dart';
import '../entrenador_identidad.dart';
import '../negocio.dart';
import '../novedades.dart';
import 'admin.dart';
import 'ajustes.dart';
import 'arqueo.dart';
import 'avisos_entrenador.dart';
import 'bandeja.dart';
import 'bandeja_marcas.dart';
import 'carga_honesta_widgets.dart';
import 'comparativa_entrenadores.dart';
import 'componentes.dart';
import 'congelaciones.dart';
import 'conciliacion.dart';
import 'diferencias_caja.dart';
import 'diseno.dart';
import 'estadisticas_adopcion.dart';
import 'gastos.dart';
import 'historial_caja.dart';
import 'hoja_liquidar.dart';
import 'hoja_liquidar_arqueo.dart';
import 'horario_gym.dart';
import 'invitados.dart';
import 'marco.dart';
import 'primitivas.dart';
import 'mi_nomina.dart';
import 'publicador.dart';
import 'mi_turno.dart';
import 'nomina.dart';
import 'panel_candado.dart';
import 'panel_comunidad.dart';
import 'panel_permisos.dart';
import 'panel_premios_hub.dart';
import 'pendiente.dart';
import 'recogida.dart';
import 'tarifas_especiales.dart';
import 'turnos_hub.dart';
import 'usuarios.dart';

/// 1.49 (A7c-10): LA fila-destino del pilar — Padding +
/// Tarjeta + insignia + título (+ detalle) + chevron —
/// en un solo constructor: _filaEnlaces, _listaDestinos
/// y el _enlace de Caja la copiaban cada uno por su
/// cuenta dentro del mismo archivo. [chevronTenue] es
/// la única diferencia de pintura entre las copias
/// (los enlaces simples lo llevan atenuado).
Widget filaDestinoPilar(
  BuildContext context,
  String titulo,
  IconData icono,
  VoidCallback accion, {
  String? detalle,
  bool chevronTenue = false,
}) {
  return Padding(
    padding: const EdgeInsets.only(bottom: AppEspacio.sm),
    child: Tarjeta(
      onTap: accion,
      child: Row(
        children: [
          IconoModuloBadge.naranja(icono),
          const SizedBox(width: AppEspacio.md),
          Expanded(
            child: detalle == null
                ? Text(titulo, style: AppTexto.cuerpo)
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(titulo, style: AppTexto.cuerpo),
                      Text(detalle,
                          style: AppTexto.metadato.copyWith(
                              color:
                                  AppColores.textoSecundario(context))),
                    ],
                  ),
          ),
          Icon(Icons.chevron_right_rounded,
              color: chevronTenue
                  ? AppColores.textoSecundario(context)
                  : null),
        ],
      ),
    ),
  );
}

class PilarNegocio extends StatefulWidget {
  final bool esDueno;

  /// P-GES-80 (1.48, F-SIS) + titular nº 6 DECIDIDO: la cuenta
  /// de solo lectura entra al pilar SOLO con la pestaña
  /// «Referencia» (Horario, Info pública y Novedades; sin
  /// Caja ni nómina).
  final bool esSoloLectura;

  const PilarNegocio(
      {super.key, required this.esDueno, this.esSoloLectura = false});

  @override
  State<PilarNegocio> createState() => _PilarNegocioState();
}

class _PilarNegocioState extends State<PilarNegocio> {
  RolSistema get _rol => widget.esSoloLectura
      ? RolSistema.soloLectura
      : widget.esDueno
          ? RolSistema.dueno
          : RolSistema.entrenador;

  late String _tab =
      pestanaNegocioValida(_rol, widget.esDueno ? 'caja' : 'entregar') ??
          'referencia';
  final Set<String> _visitados = {};

  /// 1.36 H-C1 (136-340): señal de refresco de la pestaña
  /// Caja — se incrementa al VOLVER a la pestaña y al
  /// regresar de una pantalla enlazada desde ella; la
  /// pestaña recarga sus pendientes al oírla (antes solo
  /// cargaba al montar y tras su propia liquidación, y una
  /// sync o un cobro hecho en otra pantalla la dejaban con
  /// la foto vieja).
  final ValueNotifier<int> _refrescoCaja = ValueNotifier(0);

  /// 20×20 T2 · m041a-01: las gemelas de Nómina y Mi
  /// Nómina — el refresco al volver solo estaba cableado
  /// para Caja y una Nómina ya visitada enseñaba los
  /// importes de su primera visita.
  final ValueNotifier<int> _refrescoNomina = ValueNotifier(0);
  final ValueNotifier<int> _refrescoMiNomina = ValueNotifier(0);

  // P-GES-80: las pestañas salen de la fuente única por rol
  // (pestanasNegocioPorRol en sis_admin.dart); la pestaña
  // activa siempre es una de ellas, nunca pantalla en blanco.
  static const _metaTabs = <String, ({String titulo, IconData icono})>{
    'caja': (titulo: 'Caja', icono: Icons.point_of_sale_rounded),
    'nomina': (titulo: 'Nómina y Mes', icono: Icons.payments_rounded),
    'equipo': (titulo: 'Equipo', icono: Icons.groups_rounded),
    'reglas': (titulo: 'App y Reglas', icono: Icons.tune_rounded),
    'entregar': (titulo: 'A Entregar', icono: Icons.payments_rounded),
    'minomina': (titulo: 'Mi Nómina', icono: Icons.receipt_long_rounded),
    'misturnos': (titulo: 'Mis Turnos', icono: Icons.schedule_rounded),
    'referencia': (titulo: 'Referencia', icono: Icons.menu_book_rounded),
  };

  List<({String id, String titulo, IconData icono})> get _tabs => [
        for (final id in pestanasNegocioPorRol(_rol))
          if (_metaTabs[id] != null)
            (id: id, titulo: _metaTabs[id]!.titulo, icono: _metaTabs[id]!.icono),
      ];

  @override
  void didUpdateWidget(covariant PilarNegocio oldWidget) {
    super.didUpdateWidget(oldWidget);
    // 1.50 (A7c-20): la pestaña activa se validaba solo al
    // nacer; si el rol cambia sobre el MISMO State, _tab
    // puede quedar fuera de las pestañas del rol nuevo y
    // la pila recibía un índice -1. Se revalida con el
    // oráculo de siempre (pestanaNegocioValida).
    // (pestanaNegocioValida devuelve la pedida si vale y
    // la primera del rol si no: basta comparar.)
    final valida = pestanaNegocioValida(_rol, _tab);
    if (valida != null && valida != _tab) {
      _tab = valida;
      _visitados.add(_tab);
    }
  }

  @override
  void initState() {
    super.initState();
    _visitados.add(_tab);
    MarcoNav.destinoNegocio.addListener(_aplicarDestino);
    if (MarcoNav.destinoNegocio.value != null) {
      WidgetsBinding.instance
          .addPostFrameCallback((_) => _aplicarDestino());
    }
  }

  @override
  void dispose() {
    MarcoNav.destinoNegocio.removeListener(_aplicarDestino);
    _refrescoCaja.dispose();
    _refrescoNomina.dispose();
    _refrescoMiNomina.dispose();
    super.dispose();
  }

  void _aplicarDestino() {
    final d = MarcoNav.destinoNegocio.value;
    if (d == null || !mounted) return;
    MarcoNav.destinoNegocio.value = null; // consumir
    // La lupa del dueño pide «nomina»: en Mi Caja esa
    // pestaña se llama «minomina».
    var destino = d;
    if (!widget.esDueno && d == 'nomina') destino = 'minomina';
    if (!_tabs.any((t) => t.id == destino)) return;
    setState(() {
      _tab = destino;
      _visitados.add(destino);
    });
    if (destino == 'caja') _refrescoCaja.value++;
    // 20×20 T2 · m041a-01: Nómina y Mi Nómina también
    // recargan al llegar por destino, como Caja.
    if (destino == 'nomina') _refrescoNomina.value++;
    if (destino == 'minomina') _refrescoMiNomina.value++;
  }

  void _ir(Widget pantalla) {
    Navigator.of(context).push(RutaIron(builder: (_) => pantalla));
  }

  Widget _vistaDe(String tab) {
    switch (tab) {
      case 'caja':
        return _TabCaja(
          onIr: _ir,
          refresco: _refrescoCaja,
          alVolverDePantalla: () => _refrescoCaja.value++,
        );
      case 'nomina':
        // 1.41 (G41, A2): la fila de enlaces sale de la
        // pestaña — la Nómina es el hub a pantalla
        // completa. Nada queda huérfano: la Precalculada
        // sigue en Administración y en la Lupa, y el Panel
        // del negocio en Home y en Administración (el
        // código de ambas pantallas no se toca).
        return NominaScreen(embebida: true, refresco: _refrescoNomina);
      case 'equipo':
        return _listaDestinos([
          ('Turnos del equipo', 'Programación y cierres de turno',
              Icons.schedule_rounded, () => _ir(const TurnosHubScreen())),
          ('Horario del gym', 'Visible para todos; lo edita solo el dueño',
              Icons.access_time_rounded, () => _ir(const HorarioGym())),
          ('Usuarios y accesos', 'Cuentas del equipo y de la app',
              Icons.manage_accounts_rounded,
              () => _ir(const UsuariosScreen())),
          ('Comparativa de entrenadores', 'Su trabajo, lado a lado',
              Icons.compare_arrows_rounded,
              () => _ir(const ComparativaEntrenadoresScreen())),
          ('Permisos del equipo', 'Qué puede hacer cada entrenador',
              Icons.admin_panel_settings_rounded,
              () => _ir(const PanelPermisos())),
          ('Candado de acceso', 'PIN y bloqueo de la app',
              Icons.lock_rounded, () => _ir(const PanelCandadoScreen())),
        ]);
      case 'reglas':
        return _listaDestinos([
          ('Comunicados', 'Publicar a Clientes: anuncio de portada y avisos',
              Icons.campaign_rounded,
              () => _ir(const PublicadorScreen())),
          ('Avisos a entrenadores', 'Mensajes al equipo',
              Icons.forum_rounded,
              () => _ir(const AvisosEntrenadorScreen())),
          ('Contenido y GymPedia', 'Artículos y la bandeja de contenido',
              Icons.menu_book_rounded, () => _ir(const BandejaScreen())),
          ('Premios y vales', 'El panel de premios por logros',
              Icons.emoji_events_rounded,
              () => _ir(const PremiosHubScreen())),
          ('Marcas por verificar', 'Avales de marcas con premio pendientes',
              Icons.verified_rounded,
              () => _ir(const BandejaMarcasScreen())),
          ('Comunidad', 'Reportes y actividad de la comunidad',
              Icons.groups_rounded,
              () => _ir(const ComunidadPanelScreen())),
          ('Congelaciones', 'Solicitudes y congelaciones aprobadas',
              Icons.ac_unit_rounded,
              () => _ir(const CongelacionesScreen())),
          ('Adopción de la app', 'Quién usa la app de Clientes',
              Icons.insights_rounded,
              () => _ir(const EstadisticasAdopcionScreen())),
          ('Tarifas especiales', 'Precios pactados por cliente',
              Icons.price_change_rounded,
              () => _ir(const TarifasScreen())),
          ('Info pública', 'Lo que la app publica del gym',
              Icons.public_rounded, () => _ir(const InfoPublicaScreen())),
          ('Ajustes', 'La configuración de la app',
              Icons.settings_rounded, () => _ir(const AjustesScreen())),
          ('Panel clásico', 'Exportar datos y montos (la vista anterior)',
              Icons.dashboard_customize_rounded,
              () => _ir(const AdminScreen())),
        ]);
      case 'entregar':
        return Column(
          children: [
            _filaEnlaces([
              ('Registrar gasto', Icons.money_off_rounded,
                  () => _ir(const GastosScreen())),
            ]),
            const Expanded(child: PendienteScreen(embebida: true)),
          ],
        );
      case 'referencia':
        // Titular nº 6 DECIDIDO: solo Horario, Info pública y
        // Novedades (destinosReferenciaSoloLectura). Sin Caja
        // ni nómina.
        return _listaDestinos([
          ('Horario', 'El horario del gym, en solo lectura',
              Icons.access_time_rounded, () => _ir(const HorarioGym())),
          ('Info pública', 'Lo que la app publica del gym',
              Icons.public_rounded, () => _ir(const InfoPublicaScreen())),
          ('Novedades', 'Lo que trajo tu versión y la anterior',
              Icons.auto_awesome_rounded,
              () => mostrarVitrinaNovedades(context, novedadesDeMiVersion(),
                  titulo: 'Novedades', conHistorial: true)),
        ]);
      case 'minomina':
        return MiNominaScreen(embebida: true, refresco: _refrescoMiNomina);
      case 'misturnos':
        return _listaDestinos([
          ('Mi turno', 'Abrir, cerrar y ver mi turno de hoy',
              Icons.schedule_rounded, () => _ir(const MiTurnoScreen())),
          ('Horario del gym', 'Solo lectura: lo edita el dueño',
              Icons.access_time_rounded, () => _ir(const HorarioGym())),
        ]);
      default:
        return const SizedBox.shrink();
    }
  }

  Widget _filaEnlaces(
      List<(String, IconData, VoidCallback)> enlaces) {
    // F2E-35: los enlaces del pilar son FILAS-puerta en
    // Tarjeta (insignia + título + chevron), como el resto
    // de destinos — fuera el ActionChip suelto permanente
    // sobre la pestaña («Registrar gasto» del entrenador
    // pesaba distinto que la fila del dueño hacia la
    // misma pantalla).
    return Padding(
      padding: const EdgeInsets.fromLTRB(
          AppEspacio.lg, AppEspacio.md, AppEspacio.lg, 0),
      child: Column(
        children: [
          for (final (titulo, icono, accion) in enlaces)
            filaDestinoPilar(context, titulo, icono, accion,
                chevronTenue: true),
        ],
      ),
    );
  }

  Widget _listaDestinos(
      List<(String, String, IconData, VoidCallback)> destinos) {
    return ListView(
      padding: const EdgeInsets.all(AppEspacio.lg),
      children: [
        // 1.33 (diseño): fila-destino del pilar en chip de
        // marca — este constructor compartido pinta Equipo,
        // App y Reglas y Mis Turnos: la corrección cascada
        // a sus 19 destinos (la fila vive en
        // filaDestinoPilar desde A7c-10).
        for (final (titulo, detalle, icono, accion) in destinos)
          filaDestinoPilar(context, titulo, icono, accion,
              detalle: detalle),
        // Pie de cierre del Pilar 4 (1.32, Oleada 2 F1 —
        // desviación 8 de Argón; decisión de Jc: SÍ al
        // copyright): versión de compilación, acceso a
        // Novedades y la firma, al final del scroll de las
        // listas de destinos del pilar. NO va en el Mostrador
        // (zona operativa, cero ruido). La versión sale de la
        // misma fuente que usa Ajustes (VersionApp: la real
        // del paquete instalado).
        const SizedBox(height: AppEspacio.lg),
        Center(
          child: ConVersion(
            builder: (v) => Text(
              'Versión $v',
              style: AppTexto.metadato.copyWith(
                  color: AppColores.textoSecundario(context)),
            ),
          ),
        ),
        const SizedBox(height: AppEspacio.xs),
        Center(
          child: TextButton.icon(
            icon: const Icon(Icons.auto_awesome_rounded, size: 18),
            label: const Text('Lo nuevo'),
            onPressed: () => mostrarVitrinaNovedades(
              context,
              novedadesDeMiVersion(),
              titulo: 'Novedades de mi versión',
            ),
          ),
        ),
        Center(
          child: Text(
            '© Creado por JcTr0602',
            key: const ValueKey('pie-autoria-pilar4'),
            style: AppTexto.minuscula.copyWith(
                color: AppColores.textoSecundario(context)),
          ),
        ),
        const SizedBox(height: AppEspacio.md),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final tabs = _tabs;
    return Column(
      key: const ValueKey('pilar-negocio'),
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(
              AppEspacio.lg, AppEspacio.md, AppEspacio.lg, AppEspacio.sm),
          // 1.39 (GC-08): UNA sola regla para los segmentados
          // de pilar — la de Servicios: ancho completo y
          // segmentos expandidos.
          child: SizedBox(
            width: double.infinity,
            child: SegmentedButton<String>(
              segments: [
                for (final t in tabs)
                  ButtonSegment(
                      value: t.id,
                      icon: Icon(t.icono),
                      // FIX-BANCO 1.48 (secundario a): a
                      // 360 dp, con tres pestañas de
                      // entrenador, «A Entregar» se partía
                      // en «A Entrega / r» (banco, captura
                      // 14). La etiqueta va a UNA línea y
                      // se encoge lo justo (scaleDown, el
                      // patrón del Dock): la palabra
                      // entera, nunca rota a mitad.
                      label: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text(t.titulo,
                            maxLines: 1, softWrap: false),
                      )),
              ],
              selected: {_tab},
              // 1.36 H-B1 (136-324): mismo lenguaje que el
              // pilar Clientes — tacto al elegir y fundido
              // al cambiar de segmento.
              onSelectionChanged: (s) {
                Tacto.seleccion();
                setState(() {
                  _tab = s.first;
                  _visitados.add(s.first);
                });
                // 1.36 H-C1 (136-340): volver a Caja recarga
                // sus pendientes.
                if (s.first == 'caja') _refrescoCaja.value++;
                // 20×20 T2 · m041a-01: y volver a Nómina o
                // Mi Nómina recarga las suyas.
                if (s.first == 'nomina') _refrescoNomina.value++;
                if (s.first == 'minomina') {
                  _refrescoMiNomina.value++;
                }
              },
            ),
          ),
        ),
        Expanded(
          // 1.49 (A7c-09): la pila compartida de
          // primitivas (el indexWhere sobre las pestañas
          // es el indexOf de sus ids).
          child: PilaVisitados(
            ids: [for (final t in tabs) t.id],
            actual: _tab,
            visitados: _visitados,
            prefijoKey: 'pilar-negocio',
            builder: _vistaDe,
          ),
        ),
      ],
    );
  }
}

/// La pestaña Caja del dueño: pendientes por entrenador con
/// el botón ÚNICO «Liquidar Arqueo» y los enlaces de caja.
class _TabCaja extends StatefulWidget {
  final void Function(Widget pantalla) onIr;

  /// 1.36 H-C1 (136-340): señal externa de refresco
  /// (volver a la pestaña) y aviso de regreso de una
  /// pantalla enlazada.
  final ValueNotifier<int>? refresco;
  final VoidCallback? alVolverDePantalla;

  const _TabCaja(
      {required this.onIr, this.refresco, this.alVolverDePantalla});

  @override
  State<_TabCaja> createState() => _TabCajaState();
}

/// Foto de la pestaña Caja (P-GES-25, 1.48): las tres
/// secciones con sus fallos NOMBRADOS por sección — el
/// contrato de carga honesta (P-GES-08) aplicado a esta
/// pestaña: la carga corre bajo [CargadorFuente] (generación
/// que blinda éxito, catch y finally) y un fallo de UNA
/// sección no tumba ni vacía las demás.
typedef _FotoTabCaja = ({
  List<Map<String, dynamic>> pendientes,
  List<({int telegramId, String nombre, double monto})> sinAplicar,
  List<({int telegramId, String nombre, double monto})> sinAplicarUsd,
  Map<String, Object> fallos,
});

class _TabCajaState extends State<_TabCaja> {
  final _fuente = CargadorFuente<_FotoTabCaja>();

  /// ARGON-138 P3-A1: recogidas anticipadas SIN aplicar
  /// de entrenadores que NO salen en la lista de
  /// pendientes (su pendiente es 0: la lista los omite).
  /// Sin esta foto, tras registrar una anticipada la
  /// pestaña volvía a decir «Nadie tiene efectivo
  /// pendiente de entregar.» sin rastro del dinero ya
  /// recogido — y en campo eso invita a registrarla dos
  /// veces. La fórmula es la de «Pendiente a recoger»
  /// (recogidoSinAplicarPorEntrenador). La foto en USD es
  /// su propia lista, rotulada USD; nunca se suma con la CUP.
  List<Map<String, dynamic>> get _pendientes =>
      _fuente.estado.valor?.pendientes ?? const [];
  List<({int telegramId, String nombre, double monto})> get _sinAplicar =>
      _fuente.estado.valor?.sinAplicar ?? const [];
  List<({int telegramId, String nombre, double monto})>
      get _sinAplicarUsd => _fuente.estado.valor?.sinAplicarUsd ?? const [];
  Map<String, Object> get _fallosSeccion =>
      _fuente.estado.valor?.fallos ?? const {};

  /// Cargando SIN foto buena que pintar (la recarga sobre
  /// datos conserva el contenido: no es «cargando» aquí).
  bool get _cargando =>
      _fuente.estado.estaCargando && !_fuente.estado.tieneDato;

  /// Error SIN foto buena: la pantalla de error entera.
  /// Con foto buena, el error va en su banda sobre los datos.
  bool get _fallo => _fuente.estado.conError && !_fuente.estado.tieneDato;
  // Recogida sin pendiente (campo 2026-11-20): candado
  // anti-doble-toque de la puerta de recogida de la
  // pestaña (el patrón de las demás puertas de dinero).
  bool _recogidaEnCurso = false;
  // 1.49 (A7c-17): candado de reentrada de «Liquidar
  // Arqueo» — el mismo patrón que la recogida de este
  // archivo ya tenía: sin él, un doble toque (o un toque
  // mientras la hoja tardaba en montar) abría la hoja de
  // arqueo dos veces sobre el mismo pendiente.
  bool _liquidando = false;

  @override
  void initState() {
    super.initState();
    _cargar();
    // 1.36 H-C1 (136-340): recargar al volver a la pestaña.
    widget.refresco?.addListener(_alRefrescoExterno);
  }

  @override
  void dispose() {
    widget.refresco?.removeListener(_alRefrescoExterno);
    super.dispose();
  }

  void _alRefrescoExterno() {
    if (mounted) _cargar();
  }

  /// Enlace de Caja con regreso: al cerrar la pantalla
  /// enlazada, la pestaña se refresca (136-340).
  Future<void> _irYRefrescar(Widget pantalla) async {
    await Navigator.of(context)
        .push(RutaIron(builder: (_) => pantalla));
    widget.alVolverDePantalla?.call();
  }

  /// P-GES-25 (1.48): la carga corre por el CargadorFuente
  /// de la pestaña — generación que blinda también el
  /// finally: una recarga superada no baja banderas ni pisa
  /// la foto de la carga viva.
  Future<void> _cargar() async {
    // 1.36 H-B1 (136-338): cada recarga se anuncia — el
    // «Reintentar» no gira en silencio sobre la foto vieja.
    final futura = _fuente.cargar(_cargarFoto);
    if (mounted) setState(() {});
    await futura;
    if (mounted) setState(() {});
  }

  /// La foto de la pestaña, sección a sección: pendientes
  /// es la fuente raíz (sin ella no hay foto: su fallo va al
  /// estado de la fuente); el «recogido sin aplicar» de cada
  /// moneda se lee en su propio try/catch y su fallo queda
  /// NOMBRADO en la foto, conservando la lista buena
  /// anterior de ESA sección.
  Future<_FotoTabCaja> _cargarFoto() async {
    final previa = _fuente.estado.valor;
    final fallos = <String, Object>{};
    // 1.49 (A7c-07): las tres lecturas raíz NACEN a la
    // vez y se esperan en su punto de uso — antes iban
    // en serie (pendientes → sin aplicar CUP → sin
    // aplicar USD). Cada «sin aplicar» viaja con su
    // error propio, como su try/catch de siempre.
    Future<(Map<int, double>?, Object?)> leerSinAplicar(
        bool esUsd) async {
      try {
        return (
          await recogidoSinAplicarPorEntrenador(
              moneda: esUsd ? 'USD' : 'CUP'),
          null
        );
      } catch (e) {
        return (null, e);
      }
    }

    final fLista = entrenadoresConPendiente();
    final fSinCup = leerSinAplicar(false);
    final fSinUsd = leerSinAplicar(true);
    final lista = await fLista;
    // ARGON-USD-APP 2.1: la exclusión es POR MONEDA.
    // La regla nació monomoneda (exceso > 0 ⟺
    // pendiente 0 en LA MISMA moneda); con dos
    // monedas, estar en la lista por el CUP no puede
    // esconder el exceso USD, ni al revés: cada lista
    // de exceso se filtra solo contra el pendiente de
    // SU moneda (los campos cup/usd que
    // entrenadoresConPendiente ya trae por entrenador).
    final enListaCup = {
      for (final e in lista)
        if (((e['cup'] as num?)?.toDouble() ?? 0) > 0)
          (e['telegram_id'] as num?)?.toInt(),
    };
    final enListaUsd = {
      for (final e in lista)
        if (((e['usd'] as num?)?.toDouble() ?? 0) > 0)
          (e['telegram_id'] as num?)?.toInt(),
    };
    // ARGON-138 P3-A1: el exceso «recogido sin aplicar» de
    // quien NO está en la lista (pendiente 0): la anticipada
    // registrada se sigue viendo.
    final (mapaSinAplicar, errorSinCup) = await fSinCup;
    if (errorSinCup != null) fallos['sinAplicar'] = errorSinCup;
    final (mapaSinAplicarUsd, errorSinUsd) = await fSinUsd;
    if (errorSinUsd != null) {
      fallos['sinAplicarUsd'] = errorSinUsd;
    }
    // Sección leída bien: su lista nace vacía y se rellena
    // abajo si hay excesos. Sección en fallo: conserva la
    // lista buena anterior (el error se pinta SOBRE ella).
    var excesos = mapaSinAplicar == null
        ? (previa?.sinAplicar ?? const [])
        : <({int telegramId, String nombre, double monto})>[];
    var excesosUsd = mapaSinAplicarUsd == null
        ? (previa?.sinAplicarUsd ?? const [])
        : <({int telegramId, String nombre, double monto})>[];
    final tidsExceso = [
      if (mapaSinAplicar != null)
        for (final t in mapaSinAplicar.keys)
          if (!enListaCup.contains(t)) t,
    ];
    final tidsExcesoUsd = [
      if (mapaSinAplicarUsd != null)
        for (final t in mapaSinAplicarUsd.keys)
          if (!enListaUsd.contains(t)) t,
    ];
    if (tidsExceso.isNotEmpty || tidsExcesoUsd.isNotEmpty) {
      try {
        final canon = await nombresCanonEntrenadores();
        // 1.49 (A7c-11): la lista de excesos de UNA moneda
        // sale de un solo constructor — CUP y USD copiaban
        // el patrón mapa-o-previa con el nombre de
        // respaldo; la lógica de dinero ya no vive dos
        // veces por moneda.
        List<({int telegramId, String nombre, double monto})>
            excesosDe(Map<int, double> mapa, List<int> tids) => [
                  for (final t in tids)
                    (
                      telegramId: t,
                      nombre: (canon[t] ?? '').trim().isEmpty
                          ? 'Entrenador'
                          : (canon[t] ?? '').trim(),
                      monto: mapa[t]!,
                    ),
                ];
        if (mapaSinAplicar != null) {
          excesos = excesosDe(mapaSinAplicar, tidsExceso);
        }
        if (mapaSinAplicarUsd != null) {
          excesosUsd = excesosDe(mapaSinAplicarUsd, tidsExcesoUsd);
        }
      } catch (e) {
        // Los nombres son de la sección «sin aplicar»: su
        // fallo se nombra ahí y las listas conservan la
        // foto buena anterior.
        if (tidsExceso.isNotEmpty) {
          fallos['sinAplicar'] = e;
          excesos = previa?.sinAplicar ?? const [];
        }
        if (tidsExcesoUsd.isNotEmpty) {
          fallos['sinAplicarUsd'] = e;
          excesosUsd = previa?.sinAplicarUsd ?? const [];
        }
      }
    }
    return (
      pendientes: lista,
      sinAplicar: excesos,
      sinAplicarUsd: excesosUsd,
      fallos: fallos,
    );
  }

  Future<void> _liquidar(Map<String, dynamic> e) async {
    if (_liquidando) return;
    _liquidando = true;
    try {
      await _liquidarReal(e);
    } finally {
      _liquidando = false;
    }
  }

  Future<void> _liquidarReal(Map<String, dynamic> e) async {
    final tid = (e['telegram_id'] as num?)?.toInt();
    // 1.36 H-B1 (136-339): sin telegram_id no hay silencio —
    // se dice por qué no se puede liquidar.
    if (tid == null) {
      mostrarSnackEnMessenger(
        ScaffoldMessenger.of(context),
        'Este entrenador no tiene cuenta de Telegram vinculada: '
        'no se le puede liquidar desde aquí.',
        significado: SignificadoChip.alerta,
      );
      return;
    }
    final nombre = '${e['nombre'] ?? ''}';
    final messenger = ScaffoldMessenger.of(context);
    final r = await mostrarHojaLiquidarArqueo(context,
        telegramId: tid, nombre: nombre);
    if (r == null) return;
    if (r.modo == ModoHojaArqueo.entregaC1) {
      // Modo C1: no hay Deshacer (la entrega queda en el
      // libro; igual que la pantalla C1 original).
      mostrarSnackEnMessenger(
        messenger,
        // ARGON-138 P3-B2: el monto con el formato de la
        // casa (fmtMonto: separador de miles y decimales
        // como en el resto de la app), no redondeado a
        // mano con toStringAsFixed(0).
        // 1.39 (Argón H-07): la moneda es la del
        // resultado — la pestaña C1 ya registra también
        // en USD y el aviso no puede decir CUP fijo.
        'Entrega anticipada registrada para $nombre '
        '(${fmtMonto(r.entregado)} ${r.moneda}).',
        significado: SignificadoChip.exito,
      );
    } else if (r.liquidacion == null) {
      // 20×20 T5 · S10 m043-05 (gemela de P-GES-90 en
      // por_decidir): un resultado de cierre SIN liquidación
      // no puede reventar con `!` tras cerrar la hoja — el
      // cobro YA quedó registrado y la excepción invitaba a
      // reintentarlo: se avisa en llano, sin Deshacer, y se
      // sigue a la recarga.
      mostrarSnackEnMessenger(
        messenger,
        'Liquidación registrada para $nombre.',
        significado: SignificadoChip.exito,
      );
    } else {
      mostrarAvisoLiquidacionConDeshacer(
        messenger,
        mensaje: 'Liquidación registrada para $nombre.',
        liqId: r.liquidacion!.liqId,
        // P-GES-25 (1.48): la reversión nombra su objetivo.
        objetivo: 'la liquidación de $nombre '
            '(${fmtMonto(r.liquidacion!.entregado)} ${r.liquidacion!.moneda})',
        alDeshacer: () async {
          await _cargar();
        },
      );
    }
    await _cargar();
  }

  /// Recogida sin pendiente (campo 2026-11-20): la puerta
  /// de la recogida en ESTA pestaña — visible siempre,
  /// también cuando nadie debe nada. La lista de arriba
  /// solo trae entrenadores CON pendiente y la hoja de
  /// liquidar cuelga de sus tarjetas: el entrenador que
  /// entrega en mano ANTES de subir sus pagos (o sin
  /// deber nada) no aparecía en ningún sitio y su
  /// recogida no se podía registrar desde Caja. El flujo
  /// (selector de roster completo + diálogo + op C1 con
  /// marca anticipada) es el compartido de recogida.dart,
  /// el mismo de «Pendiente a recoger».
  Future<void> _registrarRecogidaGeneral() async {
    if (_recogidaEnCurso) return;
    _recogidaEnCurso = true;
    try {
      final ok = await registrarRecogidaDesdeRoster(context);
      if (ok && mounted) await _cargar();
    } finally {
      _recogidaEnCurso = false;
    }
  }

  /// La tarjeta-puerta de la recogida (la misma forma que
  /// la de «Pendiente a recoger»): no es una fila en cero
  /// — es una ACCIÓN, y las acciones no desaparecen
  /// cuando la lista está vacía.
  Widget _entradaRecogida() {
    return Tarjeta(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Row(
            children: [
              Icon(Icons.handshake_rounded,
                  color: AppColores.naranja, size: 20),
              SizedBox(width: 8),
              Expanded(
                child: Text('¿Te entregaron dinero en mano?',
                    style: AppTexto.subtitulo),
              ),
            ],
          ),
          const SizedBox(height: 4),
          const Text(
            'Registra la recogida aunque el entrenador aún no '
            'haya subido sus pagos: se descuenta solo cuando '
            'sincronice.',
            style: AppTexto.metadato,
          ),
          const SizedBox(height: 8),
          SizedBox(
            width: double.infinity,
            child: OutlinedButton.icon(
              icon: const Icon(Icons.payments_rounded, size: 18),
              label: const Text('Registrar recogida…'),
              onPressed:
                  _recogidaEnCurso ? null : _registrarRecogidaGeneral,
              style: OutlinedButton.styleFrom(
                foregroundColor: AppColores.textoNaranja(context),
                side: const BorderSide(color: AppColores.naranja),
              ),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return ListView(
      key: const ValueKey('negocio-caja'),
      padding: const EdgeInsets.all(AppEspacio.lg),
      children: [
        const EncabezadoSeccion(titulo: 'PENDIENTE POR RECOGER'),
        // P-GES-25 (1.48): si la recarga falló pero hay foto
        // buena, el error va SOBRE los datos, con su hora —
        // nunca los sustituye (contrato P-GES-08).
        if (_fuente.estado.conError && _fuente.estado.tieneDato)
          BandaErrorSobreDatos(
            horaError: _fuente.estado.horaError,
            onReintentar: _cargar,
          ),
        if (_cargando)
          const Padding(
            padding: EdgeInsets.all(AppEspacio.lg),
            child: Center(child: CircularProgressIndicator()),
          )
        else if (_fallo)
          // Error ≠ vacío: una caída de lectura jamás se
          // pinta como «nadie debe nada». F2E-35: el error
          // es el EstadoError de la casa, no una tarjeta
          // artesanal.
          EstadoError(
            titulo: 'No se pudo leer el pendiente',
            detalle: 'No significa que nadie deba nada: '
                'reintenta.',
            onReintentar: _cargar,
          )
        else if (_pendientes.isEmpty &&
            _sinAplicar.isEmpty &&
            _sinAplicarUsd.isEmpty)
          // F2E-35: el vacío no compite con los importes
          // recogidos — si hay «sin aplicar», su sección
          // de abajo ya lo dice y esta no se pinta.
          const EstadoVacio(
            icono: Icons.payments_rounded,
            titulo: 'Nadie tiene efectivo pendiente de entregar.',
          )
        else
          for (final e in _pendientes)
            Padding(
              padding: const EdgeInsets.only(bottom: AppEspacio.sm),
              child: Tarjeta(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('${e['nombre'] ?? ''}',
                        style: AppTexto.subtitulo),
                    const SizedBox(height: AppEspacio.xs),
                    Text(
                      [
                        if (((e['cup'] as num?)?.toDouble() ?? 0) > 0)
                          '${fmtMonto((e['cup'] as num).toDouble())} CUP',
                        if (((e['usd'] as num?)?.toDouble() ?? 0) > 0)
                          '${fmtMonto((e['usd'] as num).toDouble())} USD',
                      ].join(' · '),
                      style: AppTexto.conTabulares(AppTexto.metrica),
                    ),
                    const SizedBox(height: AppEspacio.sm),
                    SizedBox(
                      width: double.infinity,
                      child: FilledButton.icon(
                        key: ValueKey(
                            'liquidar-arqueo-${e['telegram_id']}'),
                        // 1.36 H-B1 (136-339): sin telegram_id
                        // el botón nace deshabilitado.
                        onPressed: e['telegram_id'] == null ||
                                _liquidando
                            ? null
                            : () => _liquidar(e),
                        icon: const Icon(
                            Icons.account_balance_wallet_rounded,
                            size: 19),
                        label: const Text('Liquidar Arqueo'),
                      ),
                    ),
                    // F2E-35: el botón deshabilitado explica
                    // su porqué AQUÍ, junto a la tarjeta —
                    // no dentro de un flujo inalcanzable.
                    if (e['telegram_id'] == null) ...[
                      const SizedBox(height: AppEspacio.xs),
                      const Text(
                        'Este entrenador no tiene identificador '
                        'en este teléfono: su liquidación se '
                        'registra desde su ficha.',
                        style: AppTexto.metadato,
                      ),
                    ],
                  ],
                ),
              ),
            ),
        // P-GES-25 (1.48): el fallo de UNA sección del
        // «recogido sin aplicar» se nombra en su sección,
        // sobre la lista buena conservada — no tumba la
        // pestaña ni se disfraza de «sin recogidos».
        if (!_cargando &&
            !_fallo &&
            (_fallosSeccion.containsKey('sinAplicar') ||
                _fallosSeccion.containsKey('sinAplicarUsd'))) ...[
          const SizedBox(height: AppEspacio.md),
          const EncabezadoSeccion(titulo: 'RECOGIDO SIN APLICAR'),
          if (_fallosSeccion.containsKey('sinAplicar'))
            BandaErrorSobreDatos(
              horaError: _fuente.estado.horaError,
              mensaje:
                  'No se pudo actualizar el recogido sin aplicar en CUP',
              onReintentar: _cargar,
            ),
          if (_fallosSeccion.containsKey('sinAplicarUsd'))
            BandaErrorSobreDatos(
              horaError: _fuente.estado.horaError,
              mensaje:
                  'No se pudo actualizar el recogido sin aplicar en USD',
              onReintentar: _cargar,
            ),
        ],
        // ARGON-138 P3-A1: lo ya recogido y aún sin
        // aplicar se VE, aunque su dueño no deba nada:
        // la anticipada no desaparece de la pestaña al
        // registrarla.
        // 1.38: la sección se abre con cualquiera de las
        // dos monedas; cada tarjeta dice la suya.
        if (!_cargando &&
            !_fallo &&
            (_sinAplicar.isNotEmpty || _sinAplicarUsd.isNotEmpty)) ...[
          const SizedBox(height: AppEspacio.md),
          const EncabezadoSeccion(titulo: 'RECOGIDO SIN APLICAR'),
          // F2E-35: un solo modelo de doble moneda — el
          // mismo entrenador sale UNA vez con sus dos
          // importes, no dos veces separado por moneda; y
          // la etiqueta no repite el encabezado de la
          // sección: el importe manda solo.
          // 1.49 (A7c-18): la tarjeta se agrupa por
          // telegramId, NO por nombre: dos entrenadores
          // homónimos —o dos con el respaldo «Entrenador»—
          // salían fusionados en una tarjeta con los
          // importes concatenados. El nombre pintado es el
          // del primer record de ESE id.
          for (final tid in <int>{
            for (final x in _sinAplicar) x.telegramId,
            for (final x in _sinAplicarUsd) x.telegramId,
          })
            Padding(
              padding: const EdgeInsets.only(bottom: AppEspacio.sm),
              child: Tarjeta(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                        _sinAplicar
                            .where((x) => x.telegramId == tid)
                            .map((x) => x.nombre)
                            .followedBy(_sinAplicarUsd
                                .where((x) => x.telegramId == tid)
                                .map((x) => x.nombre))
                            .first,
                        style: AppTexto.subtitulo),
                    const SizedBox(height: AppEspacio.xs),
                    Text(
                      _lineaSinAplicar(tid),
                      style:
                          AppTexto.conTabulares(AppTexto.metrica),
                    ),
                    const SizedBox(height: AppEspacio.xs),
                    const Text(
                      'Ya te lo entregó en mano: se descuenta '
                      'solo cuando sincronice sus pagos.',
                      style: AppTexto.metadato,
                    ),
                  ],
                ),
              ),
            ),
          // F2E-35: «Ver en Pendiente a recoger» como
          // fila-puerta, con la gramática de los enlaces
          // de esta misma pestaña.
          _enlace(
            'Ver en Pendiente a recoger',
            'La lista completa de lo pendiente por entrenador',
            Icons.list_alt_rounded,
            // 1.49 (A7c-21): por _irYRefrescar, como los
            // demás enlaces de esta pestaña: con onIr a
            // secas, tras recoger en «Pendiente a recoger»
            // la foto de Caja volvía vieja (sin el
            // incremento de _refrescoCaja de
            // alVolverDePantalla).
            () => _irYRefrescar(const PendienteScreen()),
          ),
        ],
        const SizedBox(height: AppEspacio.md),
        // Recogida sin pendiente (campo 2026-11-20): la
        // puerta va SIEMPRE, haya o no lista de pendientes.
        _entradaRecogida(),
        const SizedBox(height: AppEspacio.md),
        const EncabezadoSeccion(titulo: 'CAJA Y ARQUEO'),
        _enlace('Arqueo: detalle e historial',
            'Expedientes de diferencia y liquidaciones pasadas',
            Icons.fact_check_rounded, () => _irYRefrescar(const ArqueoScreen())),
        _enlace('Historial de caja', 'Cierres y arqueos por fecha',
            Icons.history_rounded,
            () => _irYRefrescar(const HistorialCajaScreen())),
        _enlace('Diferencias de caja', 'Expedientes abiertos por diferencia',
            Icons.report_problem_rounded,
            () => _irYRefrescar(const DiferenciasCajaScreen())),
        _enlace('Conciliación de transferencias',
            'Transferencias por comprobar', Icons.compare_arrows_rounded,
            () => _irYRefrescar(const ConciliacionScreen())),
        _enlace('Gastos', 'Registrar y ver los gastos del gym',
            Icons.money_off_rounded,
            () => _irYRefrescar(const GastosScreen())),
      ],
    );
  }

  /// 20×20 T2 · m045a-02: la línea de importes de una
  /// tarjeta «Recogido sin aplicar»: el TOTAL por moneda
  /// de ese entrenador (antes la línea enumeraba cada
  /// recogida y obligaba a sumar a mano); con varias
  /// recogidas en la misma moneda, el conteo viaja junto
  /// al total para que la enumeración no se pierda.
  String _lineaSinAplicar(int tid) {
    String parte(
        List<({int telegramId, String nombre, double monto})> fuente,
        String moneda) {
      final deEl = [for (final x in fuente) if (x.telegramId == tid) x];
      if (deEl.isEmpty) return '';
      final total = deEl.fold<double>(0, (s, x) => s + x.monto);
      return '${fmtMonto(total)} $moneda'
          '${deEl.length > 1 ? ' (${deEl.length} recogidas)' : ''}';
    }

    return [
      parte(_sinAplicar, 'CUP'),
      parte(_sinAplicarUsd, 'USD'),
    ].where((p) => p.isNotEmpty).join(' · ');
  }

  Widget _enlace(
      String titulo, String detalle, IconData icono, VoidCallback accion) {
    // 1.33 (diseño): los enlaces de «Caja y Arqueo»
    // (Arqueo, Historial, Diferencias, Conciliación,
    // Gastos) en el mismo chip de marca que el resto de
    // filas-destino del pilar — la fila compartida
    // filaDestinoPilar (A7c-10).
    return filaDestinoPilar(context, titulo, icono, accion,
        detalle: detalle);
  }
}
