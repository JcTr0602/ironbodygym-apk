/// 1.32 «Mostrador Táctico» — Pilar 2 · CLIENTES.
///
/// El directorio y sus vistas de trabajo como UN solo pilar:
/// - Directorio: BuscarScreen embebida (sus chips de estado —
///   Todos, Al día, Vencidos, Por vencer, Sin foto — son los
///   chips del plano; el salto con contexto del Pulso del Día
///   llega por [MarcoNav] con el filtro ya puesto).
/// - Vencimientos: ListasScreen embebida con sus 5 pestañas
///   (Hoy · Por vencer · Atrasados −30d · +30d · Al día).
/// - Invitados/Plus: InvitadosScreen embebida (ya traía su
///   modo embebido desde la v1.6.0), sobre la caché local
///   endurecida del saneamiento.
/// - Avisos WhatsApp (solo dueño): BandejaWhatsappScreen
///   embebida, con su foco secuencial volátil y SIN marcado
///   automático al volver (descartado por Jc en 2026-11-03 y
///   otra vez en el veredicto g132).
///
/// Arriba: Inscribir y Control de Acceso a 1 toque (G-73) y,
/// para el dueño, la Papelera. Las vistas visitadas quedan
/// montadas (IndexedStack perezoso): cambiar de segmento no
/// pierde el scroll ni la búsqueda en curso.
library;

import 'dart:async';

import 'package:flutter/material.dart';

import '../negocio.dart';
import '../permisos_entrenador.dart';
import '../sync.dart';
import 'bandeja_whatsapp.dart';
import 'buscar.dart';
import 'control_acceso.dart';
import 'diseno.dart';
import 'inscribir.dart';
import 'invitados.dart';
import 'listas.dart';
import 'marco.dart';
import 'primitivas.dart';
import 'papelera.dart';
import 'permisos_ui.dart';

class PilarClientes extends StatefulWidget {
  final bool esDueno;

  const PilarClientes({super.key, required this.esDueno});

  @override
  State<PilarClientes> createState() => _PilarClientesState();
}

/// 1.35 (UI-08): la cifra de la insignia del segmento
/// Vencimientos — los que vencen HOY más los atrasados
/// que aún no tienen aviso vigente. Se calcula con las
/// MISMAS funciones que alimentan Listas (vencenHoy /
/// atrasados / avisadosVigentesConFecha) y con su mismo
/// filtro de protegidos: la insignia nunca promete un
/// número distinto del que la pestaña enseña.
///
/// 1.36 (136-237 · PORTAR AL FUNDIR con el carril de
/// campo, dueño de este archivo): la fórmula única vive
/// ahora en la capa de datos (`conteoPastillaVencimientos`
/// en negocio.dart) y esta función solo delega en su
/// gemela de negocio; la insignia además DECLARA su
/// fórmula en el Tooltip del segmento («Vencen hoy +
/// atrasados sin avisar»).
Future<int> conteoInsigniaVencimientos() =>
    conteoInsigniaVencimientosDatos();

/// 1.35 (campo nº 13): la fila de acciones del pilar
/// (Inscribir · Control de Acceso · Papelera) como bloque
/// plegable: al bajar por la vista, colapsa a cero con el
/// mismo gesto que la identidad de la cabecera (UI-22) y
/// la lista gana su alto entero; al volver arriba,
/// regresa. Los segmentos NO se pliegan: son la navegación
/// del pilar y quedarse sin ellos a mitad de lista
/// dejaría al usuario sin cambio de vista.
class AccionesPilarClientes extends StatelessWidget {
  final bool esDueno;
  final bool plegadas;
  final VoidCallback onInscribir;
  final VoidCallback onAcceso;
  final VoidCallback onPapelera;

  const AccionesPilarClientes({
    super.key,
    required this.esDueno,
    required this.plegadas,
    required this.onInscribir,
    required this.onAcceso,
    required this.onPapelera,
  });

  @override
  Widget build(BuildContext context) {
    final reducido = MediaQuery.disableAnimationsOf(context);
    // 1.38 (G14): la fila de acciones va COMPACTA — 40 dp
    // y rótulos en UNA línea (antes «Control de Acceso»
    // partía en dos y la fila se comía ~76 dp de la
    // primera pantalla; el protagonista del pilar es el
    // listado). El rótulo se encoge con FittedBox antes
    // que partirse: nunca se corta ni se apila. Las
    // acciones siguen a un toque y evidentes, y el
    // plegado al bajar no cambia.
    // ARGON-RESTO-A (D1): sin densidad compacta ni
    // objetivo encogido — con ambos, el botón de 40 dp
    // nominales se renderizaba en 32. Hoy: 40 dp reales
    // con objetivo acolchado. (D2): el estilo del botón
    // con relleno NO se comparte con el de contorno: cada
    // uno nace de su propio styleFrom.
    final estiloAccion = FilledButton.styleFrom(
      minimumSize: const Size(0, 40),
      padding:
          const EdgeInsets.symmetric(horizontal: AppEspacio.sm),
      tapTargetSize: MaterialTapTargetSize.padded,
      textStyle:
          AppTexto.etiqueta.copyWith(fontWeight: FontWeight.w600),
    );
    final estiloAccionContorno = OutlinedButton.styleFrom(
      minimumSize: const Size(0, 40),
      padding:
          const EdgeInsets.symmetric(horizontal: AppEspacio.sm),
      tapTargetSize: MaterialTapTargetSize.padded,
      textStyle:
          AppTexto.etiqueta.copyWith(fontWeight: FontWeight.w600),
    );
    return AnimatedSize(
      duration: reducido ? Duration.zero : AppMovimiento.media,
      curve: AppMovimiento.curvaSuave,
      alignment: Alignment.topCenter,
      child: plegadas
          ? const SizedBox.shrink(
              key: ValueKey('clientes-acciones-plegadas'))
          : Padding(
              key: const ValueKey('clientes-acciones-plenas'),
              // ARGON-RESTO-A (D1): el aire superior baja
              // a xs — las acciones ya rinden su objetivo
              // completo y la cabecera del Directorio
              // conserva el presupuesto de G14.
              padding: const EdgeInsets.fromLTRB(
                  AppEspacio.lg, AppEspacio.xs, AppEspacio.lg, 0),
              child: Row(
                children: [
                  Expanded(
                    // ARGON-RESTO-A (D2): «Control de
                    // Acceso» recibe más ancho que
                    // «Inscribir» (flex 3 contra 2): a
                    // 360 dp su rótulo se encogía a
                    // ~10 px; hoy entra a tamaño natural.
                    flex: 2,
                    child: FilledButton.icon(
                      key: const ValueKey('clientes-inscribir'),
                      onPressed: onInscribir,
                      style: estiloAccion,
                      icon: const Icon(Icons.person_add_rounded,
                          size: 18),
                      label: const FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text('Inscribir',
                            maxLines: 1, softWrap: false),
                      ),
                    ),
                  ),
                  // 1.36 (136-247 · PORTAR AL FUNDIR con el
                  // carril de campo, dueño de este archivo):
                  // «Control de Acceso» solo se ofrece al
                  // dueño — su destino rechaza a cualquier
                  // otro rol con una pantalla muerta, así que
                  // ofrecerlo al entrenador era un toque a un
                  // callejón. Gate en la OFERTA, como la
                  // Papelera vecina (solo esDueno).
                  if (esDueno) ...[
                    const SizedBox(width: AppEspacio.sm),
                    Expanded(
                      flex: 3,
                      child: OutlinedButton.icon(
                        key: const ValueKey('clientes-acceso'),
                        onPressed: onAcceso,
                        style: estiloAccionContorno,
                        icon: const Icon(Icons.badge_rounded, size: 18),
                        label: const FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text('Control de Acceso',
                              maxLines: 1, softWrap: false),
                        ),
                      ),
                    ),
                  ],
                  if (esDueno)
                    IconButton(
                      key: const ValueKey('clientes-papelera'),
                      tooltip: 'Papelera',
                      visualDensity: VisualDensity.compact,
                      icon: const Icon(Icons.delete_outline_rounded),
                      onPressed: onPapelera,
                    ),
                ],
              ),
            ),
    );
  }
}

class _PilarClientesState extends State<PilarClientes> {
  String _segmento = 'directorio';
  int _tabListas = 0;
  int _epochListas = 0;
  String? _filtroBuscar;
  int _epochBuscar = 0;
  final Set<String> _visitados = {'directorio'};

  /// 1.35 (campo nº 13): las acciones del pilar se
  /// pliegan al bajar (histéresis 140/60, la de UI-22) —
  /// la cabecera del Directorio dejaba de comerse media
  /// pantalla solo en Vencimientos; ahora el pilar entero
  /// respira igual.
  bool _accionesPlegadas = false;

  bool _alDesplazar(ScrollNotification n) {
    if (n is ScrollUpdateNotification &&
        n.metrics.axis == Axis.vertical) {
      final p = n.metrics.pixels;
      if (p > 140 && !_accionesPlegadas) {
        setState(() => _accionesPlegadas = true);
      } else if (p < 60 && _accionesPlegadas) {
        setState(() => _accionesPlegadas = false);
      }
    }
    return false;
  }

  /// 1.35 (UI-08): cifra de la insignia de Vencimientos.
  /// Null = aún sin leer (o lectura fallida): no se pinta
  /// insignia — nunca un cero falso (doctrina SYNC-12).
  int? _urgenciaVenc;
  StreamSubscription<SyncStatus>? _subSync;

  /// 1.36 H-B1 (136-337): token de generación — solo el
  /// conteo MÁS RECIENTE aplica su resultado; una lectura
  /// lenta anterior no pisa la cifra fresca.
  int _genUrgencia = 0;

  // 1.50 (A7c-19): candado de la puerta «Inscribir» del pilar.
  bool _inscribirEnCurso = false;

  // 1.50 (A7c-06): coalescencia de ráfagas del conteo —
  // si ya hay uno en vuelo, los disparos nuevos se anotan
  // y al terminar corre UNA pasada más (la final manda);
  // antes cada idle/segmento/destino lanzaba su lectura.
  bool _conteoUrgenciaEnCurso = false;
  bool _conteoUrgenciaPendiente = false;

  Future<void> _contarUrgencia() async {
    if (_conteoUrgenciaEnCurso) {
      _conteoUrgenciaPendiente = true;
      return;
    }
    _conteoUrgenciaEnCurso = true;
    try {
      do {
        _conteoUrgenciaPendiente = false;
        final gen = ++_genUrgencia;
        try {
          final n = await conteoInsigniaVencimientos();
          // 1.50 (A7c-06): sin cambio de cifra no hay
          // setState — el pilar no se reconstruye por un
          // conteo que confirma el número ya pintado.
          if (mounted && gen == _genUrgencia && n != _urgenciaVenc) {
            setState(() => _urgenciaVenc = n);
          }
        } catch (_) {
          // Sin lectura, sin insignia: el segmento no afirma
          // una cifra que no pudo comprobar.
        }
      } while (_conteoUrgenciaPendiente && mounted);
    } finally {
      _conteoUrgenciaEnCurso = false;
    }
  }

  List<String> get _segmentos => [
        'directorio',
        'vencimientos',
        'invitados',
        if (widget.esDueno) 'avisos',
      ];

  @override
  void initState() {
    super.initState();
    MarcoNav.destinoClientes.addListener(_aplicarDestino);
    // 1.35 (UI-08): la insignia se cuenta al nacer y se
    // recuenta cada vez que la sync queda en reposo (la
    // foto del espejo pudo cambiar).
    _contarUrgencia();
    _subSync = SyncEngine.instance.statusStream.listen((s) {
      if (s.phase == SyncPhase.idle) _contarUrgencia();
    });
    // Un destino pedido ANTES de montar el pilar (arranque
    // directo con salto) se aplica al nacer.
    if (MarcoNav.destinoClientes.value != null) {
      WidgetsBinding.instance
          .addPostFrameCallback((_) => _aplicarDestino());
    }
  }

  @override
  void didUpdateWidget(covariant PilarClientes oldWidget) {
    super.didUpdateWidget(oldWidget);
    // 1.50 (A7c-20): los segmentos válidos derivan de
    // widget.esDueno en cada build, pero la selección solo
    // se validaba al nacer: si el rol cambia sobre el MISMO
    // State (p. ej. deja de ser dueño con «avisos» elegido),
    // la selección quedaba huérfana y la pila recibía un
    // índice -1. Se revalida aquí: cae al primer segmento.
    if (!_segmentos.contains(_segmento)) {
      _segmento = _segmentos.first;
      _visitados.add(_segmento);
    }
  }

  @override
  void dispose() {
    MarcoNav.destinoClientes.removeListener(_aplicarDestino);
    _subSync?.cancel();
    super.dispose();
  }

  void _aplicarDestino() {
    final d = MarcoNav.destinoClientes.value;
    if (d == null || !mounted) return;
    MarcoNav.destinoClientes.value = null; // consumir
    if (!_segmentos.contains(d.segmento)) return;
    setState(() {
      _segmento = d.segmento;
      _visitados.add(d.segmento);
      if (d.tabListas != null) {
        _tabListas = d.tabListas!;
        _epochListas++; // ListasScreen lee «inicial» al nacer
      }
      if (d.filtro != null) {
        _filtroBuscar = d.filtro;
        _epochBuscar++; // BuscarScreen lee «filtroInicial» al nacer
      }
    });
    // E3 (C5-02): un salto de destino también es un cambio
    // de contexto: la insignia se recuenta al aplicarlo.
    _contarUrgencia();
  }

  void _ir(Widget pantalla) {
    Navigator.of(context).push(RutaIron(builder: (_) => pantalla));
  }

  Widget _vistaDe(String segmento) {
    switch (segmento) {
      case 'vencimientos':
        return ListasScreen(
          key: ValueKey('pilar-listas-$_epochListas'),
          embebida: true,
          inicial: _tabListas,
          // E3 (C5-02): marcar avisado, cobrar o volver de
          // la ficha recuentan la insignia al momento.
          alCambiarDatos: () {
            _contarUrgencia();
          },
        );
      case 'invitados':
        return const InvitadosScreen(embebido: true);
      case 'avisos':
        return const BandejaWhatsappScreen(embebida: true);
      case 'directorio':
      default:
        return BuscarScreen(
          key: ValueKey('pilar-buscar-$_epochBuscar'),
          embebida: true,
          filtroInicial: _filtroBuscar,
        );
    }
  }

  /// 1.40 (E1-G-2): elegir segmento — el mismo efecto que
  /// tenía el onSelectionChanged del SegmentedButton.
  void _elegirSegmento(String valor) {
    if (valor == _segmento) return;
    // 1.35 (UI-02): cambiar de segmento se siente.
    Tacto.seleccion();
    setState(() {
      _segmento = valor;
      _visitados.add(valor);
    });
    // E3 (C5-02): al volver a un segmento la insignia se
    // recuenta: marcar avisado es local y cobrar desde la
    // ficha no pasa por la sync — sin este recuento la
    // insignia prometía trabajo ya hecho.
    _contarUrgencia();
  }

  /// 1.40 (E1-G-2): pastilla de segmento — ancho por
  /// contenido, etiqueta en una línea que jamás se parte
  /// (softWrap: false) y objetivo táctil acolchado de 48,
  /// como los chips de filtro del Directorio (RD-5). Sin
  /// marca de verificación al seleccionar: el icono de la
  /// sección se queda en ambos estados (la selección se
  /// lee en el tinte del chipTheme), como en el
  /// SegmentedButton que sustituye.
  Widget _pastillaSegmento(String valor, IconData icono, String etiqueta,
      {bool conInsignia = false}) {
    // 1.35 (UI-08): la urgencia se ve antes de entrar —
    // solo si es mayor que cero (la regla del cero de Jc)
    // y solo si la cifra se pudo leer.
    final muestraInsignia =
        conInsignia && _urgenciaVenc != null && _urgenciaVenc! > 0;
    Widget rotulo = Text(etiqueta, softWrap: false);
    if (muestraInsignia) {
      rotulo = Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          rotulo,
          const SizedBox(width: 6),
          // La cifra DENTRO de la pastilla, tras el texto:
          // es el mismo Badge de siempre pero EN EL FLUJO
          // (sin hijo que tapar), no flotando sobre la
          // etiqueta — así la pastilla crece lo que la
          // cifra mide y desaparece la reserva de 16 dp
          // que el Badge flotante exigía para no tapar la
          // última letra.
          Badge(
            isLabelVisible: true,
            label: Text('${_urgenciaVenc!}'),
          ),
        ],
      );
    }
    // 1.36 (136-237): la cifra DECLARA su fórmula donde se
    // pinta (pulsación larga): no es la suma de las
    // pestañas, es el trabajo de aviso que queda por hacer.
    if (conInsignia) {
      rotulo = Tooltip(
        message: 'Vencen hoy + atrasados sin avisar',
        child: rotulo,
      );
    }
    return ChoiceChip(
      key: ValueKey('segmento-$valor'),
      avatar: Icon(icono, size: 18),
      label: rotulo,
      selected: _segmento == valor,
      showCheckmark: false,
      materialTapTargetSize: MaterialTapTargetSize.padded,
      onSelected: (_) => _elegirSegmento(valor),
    );
  }

  @override
  Widget build(BuildContext context) {
    final segmentos = _segmentos;
    return NotificationListener<ScrollNotification>(
      onNotification: _alDesplazar,
      child: Column(
      key: const ValueKey('pilar-clientes'),
      children: [
        // Acciones del pilar (G-73): inscribir y pase diario /
        // control de acceso a 1 toque; papelera del dueño.
        // 1.35 (campo nº 13): se pliegan al bajar.
        AccionesPilarClientes(
          esDueno: widget.esDueno,
          plegadas: _accionesPlegadas,
          onInscribir: () async {
            // 1.50 (A7c-19): candado de reentrada antes del
            // await del permiso y mounted antes de navegar —
            // un doble toque ya no empuja InscribirScreen
            // dos veces ni usa el context tras dispose.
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
          onAcceso: () => _ir(const ControlAccesoScreen()),
          onPapelera: () => _ir(const PapeleraScreen()),
        ),
        // Segmentos del pilar.
        // 1.40 (E1-G-2): la regla GC-08 (ancho completo y
        // segmentos expandidos a partes iguales) partía las
        // etiquetas por sílabas a 360–420 dp: a cada segmento
        // le tocaban ~82 dp y «Vencimientos» necesita ~120.
        // La tira pasa a pastillas de ANCHO POR CONTENIDO en
        // fila desplazable — el patrón de chips de la casa —:
        // la etiqueta nace de su texto en UNA línea, la
        // altura de la tira es constante a cualquier ancho y
        // escala de fuente, y si la fila no cabe, se
        // desplaza. La insignia de Vencimientos vive DENTRO
        // de su pastilla, tras el texto y en el flujo (sin
        // la reserva de aire de 16 dp que exigía la pastilla
        // flotante del Badge).
        Padding(
          padding: const EdgeInsets.fromLTRB(
              AppEspacio.lg, AppEspacio.sm, AppEspacio.lg, AppEspacio.xs),
          // El ChoiceChip exige un ancestro Material para
          // su tinta y el SegmentedButton no lo exigía: con
          // la superficie transparente el pilar sigue
          // siendo autosuficiente se monte donde se monte
          // (en la cáscara manda el Material del Scaffold).
          child: Material(
            type: MaterialType.transparency,
            child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                _pastillaSegmento(
                    'directorio', Icons.people_rounded, 'Directorio'),
                const SizedBox(width: 8),
                _pastillaSegmento('vencimientos',
                    Icons.event_busy_rounded, 'Vencimientos',
                    conInsignia: true),
                const SizedBox(width: 8),
                _pastillaSegmento('invitados',
                    Icons.card_membership_rounded, 'Invitados/Plus'),
                if (widget.esDueno) ...[
                  const SizedBox(width: 8),
                  _pastillaSegmento(
                      'avisos', Icons.forum_rounded, 'Avisos WhatsApp'),
                ],
              ],
            ),
            ),
          ),
        ),
        Expanded(
          // 1.35 (UI-01): mismo fundido al cambiar de
          // segmento, sin remontar las vistas visitadas.
          // 1.49 (A7c-09): la pila compartida de primitivas.
          child: PilaVisitados(
            ids: segmentos,
            actual: _segmento,
            visitados: _visitados,
            prefijoKey: 'pilar-clientes',
            builder: _vistaDe,
          ),
        ),
      ],
      ),
    );
  }
}
