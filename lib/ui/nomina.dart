import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../auth.dart';
import '../localdb.dart';
import '../adelantos.dart';
import '../bloque3.dart';
import '../cierre_mes.dart' as cierre_logica;
import '../negocio.dart';
import '../nomina_bonos.dart';
import '../nomina_calc.dart';
import '../nomina_foto.dart';
import '../nomina_precalc.dart';
import '../permisos_entrenador.dart';
import '../servicios.dart' as servicios_lib;
import '../tiempo.dart';
import 'app_bar.dart';
import 'cierre_mes.dart';
import 'cierre_nomina_imagen.dart';
import 'componentes.dart';
import 'liquidaciones_historial.dart';
import 'pagaron_mes.dart';
import 'solicitudes_adelanto.dart';
import 'diseno.dart';
import 'primitivas.dart';
import 'hoja_accion.dart';
import 'mi_nomina.dart';
import 'skeleton.dart';
import '../errores_sync.dart';
import '../app_log.dart';

/// F3B-15 (1.48), PURO: el grupo de orden de una nómina
/// en la lista del dueño — 0 = pendiente con importe
/// (manda primero: es lo que falta por pagar), 1 = el
/// resto (liquidada o sin importe), que además se pinta
/// atenuado. No toca ninguna cifra: solo ordena y tiñe.
int grupoOrdenNomina({required bool liquidada, required double total}) =>
    (!liquidada && total != 0) ? 0 : 1;

/// F3B-15 (1.48), PURO: las claves ordenadas
/// pendientes-primero, ESTABLE dentro de cada grupo (el
/// orden de entrada se conserva entre iguales).
List<String> ordenarNominaPendientesPrimero(
  List<String> claves, {
  required bool Function(String) liquidada,
  required double Function(String) total,
}) {
  final idx = List<int>.generate(claves.length, (i) => i);
  idx.sort((a, b) {
    final ga = grupoOrdenNomina(
        liquidada: liquidada(claves[a]), total: total(claves[a]));
    final gb = grupoOrdenNomina(
        liquidada: liquidada(claves[b]), total: total(claves[b]));
    final c = ga.compareTo(gb);
    return c != 0 ? c : a.compareTo(b);
  });
  return [for (final i in idx) claves[i]];
}

/// F3B-15 (1.48), PURO: el resumen de progreso del mes
/// para la tarjeta del dueño — cuántas van liquidadas de
/// cuántas, y el pendiente total de pagar (la suma de los
/// netos NO liquidados, con la misma fórmula de siempre).
({int liquidadas, int total, double pendiente}) resumenProgresoNomina(
  List<String> claves, {
  required bool Function(String) liquidada,
  required double Function(String) totalDe,
}) {
  var liq = 0;
  var pend = 0.0;
  for (final c in claves) {
    if (liquidada(c)) {
      liq++;
    } else {
      pend += totalDe(c);
    }
  }
  return (liquidadas: liq, total: claves.length, pendiente: pend);
}

/// v1.3.7 (Fase A, 6.1): pre-cálculo de nómina mensual.
/// v1.3.9 Sprint 3 (#8): + bono manual editable por el dueño.
/// Fórmula (Jc): (clientes que pagaron el mes) × 150 CUP + bono manual.
/// El dueño ve todo; el entrenador ve su tarjeta en el Home.
class NominaScreen extends StatefulWidget {
  /// 1.32 «Mostrador Táctico»: embebida = pestaña «Nómina y
  /// Mes» del Pilar 4 (sin su AppBar). Lee la foto sellada
  /// igual que siempre: el cálculo no se retoca.
  final bool embebida;

  /// 1.41 (G41): mes inicial ('YYYY-MM') al abrir — la ruta
  /// bidireccional con el Cierre de mes (su Paso 3 «Ir a
  /// liquidar» y su Paso 2 aterrizan aquí EN el mes del
  /// cierre). Null = el mes en curso, como siempre.
  final String? mesInicial;

  /// 20×20 T2 · m041a-01: señal externa de refresco (el
  /// pilar la incrementa al VOLVER a la pestaña): la
  /// pestaña ya visitada recarga en vez de enseñar los
  /// importes de su primera visita — el refresco al
  /// volver solo estaba cableado para Caja.
  final ValueNotifier<int>? refresco;
  const NominaScreen(
      {super.key, this.embebida = false, this.mesInicial, this.refresco});

  @override
  State<NominaScreen> createState() => _NominaScreenState();
}

/// 1.49 (A9e-04): el tipo del desglose por entrenador,
/// nombrado para poder memorizarlo entre builds.
typedef DesgloseEntrenadorNomina = ({
  double base,
  double bono,
  double comision,
  int dosis,
  double adelantos,
  double deuda,
  double total,
  ({
    double? base,
    double? tarifa,
    double bonos,
    double comisiones,
    double adelantos,
    double deudaEntrante,
    double? neto,
  })? foto,
});

class _NominaScreenState extends State<NominaScreen> {
  bool _cargando = true;
  // (1.36 H-A2 136-802) triestado de carga: el fallo se pinta
  // con EstadoError y reintento, nunca como nómina vacía sana.
  String? _errorCarga;
  // Pasada 2 de Argón (1.20): candado de las acciones de
  // dinero de esta pantalla (bono, tarifa) contra doble toque.
  bool _operando = false;
  int _clientesPagados = 0;
  // 1.41 (G41): cobertura del mes cargado (clientes con el
  // mes pagado según su pagado_hasta vigente, sin Cuentas a
  // la Casa): la línea secundaria de la banda, junto a la
  // base, para que no se confundan (la base cuenta pagos
  // FECHADOS en el mes; esta cuenta cobertura). null si la
  // lectura falló — la línea no nace, nunca un número
  // inventado. Solo información: no alimenta ningún cálculo.
  int? _conMesPagado;
  // 1.41 (G41): el mes SELECCIONADO en el selector de la
  // cabecera ('YYYY-MM'); vacío = el mes en curso. Un mes
  // pasado CERRADO se consulta en solo lectura (sus
  // cifras son las congeladas de cada liquidación, como
  // manda la foto); un mes pasado aún abierto sigue
  // operable (N141-01-01, ver _soloLectura).
  String _prefSel = '';
  // 1.41 (G41): solicitudes de adelanto pendientes de
  // resolver (solo dueño): alimentan el banner condicional
  // que lleva a SolicitudesAdelantoScreen sin salir de
  // Nómina (FR-16).
  int _solicitudesPendientes = 0;
  // 1.50 (A9e-18): la lectura de solicitudes falló en esta
  // carga — el conteo 0 no se pinta como «ninguna»: se
  // declara, como ya hace Mi Nómina (G-A-30).
  bool _solicitudesFallo = false;
  // 1.41 (G41): progreso del cierre del mes que abre la
  // puerta compacta del final (verificados/total); null si
  // la evaluación falló — la puerta nace sin badge, no con
  // un número inventado.
  ({int verificados, int total})? _cierreProgreso;
  // 1.41 (G41): el mes al que apunta la puerta del cierre
  // (el seleccionado si es pasado; el anterior si se está
  // en el mes en curso).
  String _prefCierre = '';
  // v1.4.0: sello del pre-cálculo ("Actualizado: ...").
  String _actualizadoEtiqueta = '';
  // UI136-13: el prefijo YYYY-MM del mes CARGADO en
  // pantalla. Lo fija _cargarDatos y lo consume la foto de
  // cierre (antes la foto lo releía del reloj: cruzar la
  // medianoche del cambio de mes rotulaba los datos del
  // mes saliente con el nombre del entrante).
  String _prefCargado = '';

  /// 1.39 (Argón M5-12): el mes VIGENTE de la pantalla: el
  /// CARGADO, no el del reloj. Varias acciones releían
  /// hoyHabanaIso() y, con la pantalla abierta cruzando el
  /// fin de mes, operaban sobre el mes nuevo contra los
  /// datos del viejo.
  String get _prefVigente => _prefCargado.isNotEmpty
      ? _prefCargado
      : NominaCalc.prefMesActual();

  /// 1.41 (G41): ¿el mes cargado es el mes en curso?
  bool get _esMesActual =>
      _prefVigente == NominaCalc.prefMesActual();

  bool get _esMesPasado =>
      _prefVigente.compareTo(NominaCalc.prefMesActual()) < 0;

  /// ¿Están liquidados TODOS los entrenadores en el mes
  /// cargado? El mapa de liquidadas de la foto trae a
  /// todas las personas, no solo a las visibles en esta
  /// sesión.
  bool get _todasLiquidadas {
    if (_nominaLiquidadaMes.isEmpty) return false;
    return _nominaLiquidadaMes.values.every((v) => v == true);
  }

  /// 1.41 (G41) + N141-01-01 (Neon, confirmado): un mes
  /// pasado se pinta en solo lectura SOLO si su historia
  /// ya está cerrada — todos los entrenadores liquidados
  /// o el mes marcado cerrado en el Cierre guiado. Un mes
  /// pasado AÚN ABIERTO (sin liquidar, o liquidado a
  /// medias) sigue operable: el Cierre guiado manda a
  /// esta pantalla con «Ir a liquidar» sobre el mes del
  /// cierre, y una liquidación vencida no puede quedar
  /// sin ninguna vía en la app tras la medianoche del
  /// día 1. La consulta de un mes cerrado, eso sí, no
  /// reescribe su historia.
  bool get _soloLectura =>
      !_esMesActual &&
      (!_esMesPasado || _todasLiquidadas || _mesMarcadoCerrado);
  // v1.3.9: lista de bonos por entrenador [{id, entrenador, monto, nota}]
  List<Map<String, dynamic>> _bonos = [];
  double _tarifa = 150;
  // v1.8.0: comisión por dosis del mes por entrenador (clave
  // 'duany'/'gabriel'; el entrenador además la ve bajo 'mi').
  Map<String, ({int dosis, double total})> _comisionDosis = {};

  // v1.8.0: adelantos — personas (username -> identidad APK),
  // libro del mes en curso por entrenador, eventos completos y
  // si la nómina del mes ya está liquidada para cada uno.
  Map<String, ({String id, int? telegramId, String nombre})>
      _personasAdelantos = {};
  Map<String, MesLibroAdelantos> _libroMes = {};
  Map<String, List<Map<String, dynamic>>> _eventosAdelantos = {};
  Map<String, bool> _nominaLiquidadaMes = {};
  // N141-01-01: el mes cargado está marcado cerrado en
  // el Cierre guiado (su constancia `cerradoEn` en la
  // meta `cierre_mes_<pref>`): alimenta el solo lectura
  // aunque la foto de liquidadas no haya bajado aún.
  bool _mesMarcadoCerrado = false;
  // 1.39 (G-A-26): de las liquidadas, cuáles SOLO constan
  // por la op aún en cola de este teléfono (sin espejo ni
  // op aplicada): su chip se rotula «Marcada como pagada ·
  // se sincronizará», no «✓ nómina pagada».
  Map<String, bool> _nominaPendienteSyncMes = {};
  // P-GES-31 (GES-204 A-01/B-04): ventas de servicio de cada
  // entrenador que aún viven solo en la cola de ESTE
  // teléfono (su comisión no entra en el neto de la foto):
  // la tarjeta lo dice FIJO, no solo el diálogo de liquidar.
  // null = la comprobación FALLÓ en la carga (no vale como
  // cero: la tarjeta lo declara y liquidar se bloquea).
  Map<String, int?> _ventasSinSubirMes = {};
  // 1.32 (H-DIN-1, cerrojo (b)): la foto de liquidación (fila
  // del espejo u op local) de cada entrenador liquidado, para
  // que su tarjeta pinte las cifras CONGELADAS con las que se
  // liquidó y no el cálculo vivo del mes ya cerrado.
  Map<String, Map<String, dynamic>?> _fotosLiquidadas = {};
  // T22 (1.20): confirmación de recepción por entrenador
  // (espejo u op local), para mostrar el acuse al dueño.
  Map<String, Map<String, dynamic>?> _confirmacionMes = {};

  @override
  void initState() {
    super.initState();
    // 1.41 (G41): el mes de partida lo puede fijar la ruta
    // (el Cierre de mes aterriza en SU mes); sin ruta, el
    // mes en curso de siempre.
    _prefSel = widget.mesInicial ?? '';
    _cargar();
    // 20×20 T2 · m041a-01: recargar al oír la señal de
    // refresco del pilar (volver a la pestaña).
    widget.refresco?.addListener(_alRefrescoExterno);
  }

  @override
  void didUpdateWidget(covariant NominaScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.refresco != widget.refresco) {
      oldWidget.refresco?.removeListener(_alRefrescoExterno);
      widget.refresco?.addListener(_alRefrescoExterno);
    }
  }

  void _alRefrescoExterno() {
    if (mounted) _cargar();
  }

  @override
  void dispose() {
    widget.refresco?.removeListener(_alRefrescoExterno);
    super.dispose();
  }

  // (M2-A A4) generación de carga: dos _cargar solapados (p.
  // ej. pull-to-refresh + retorno de un diálogo) podían
  // terminar fuera de orden y la foto VIEJA pisaba la fresca;
  // solo chequeaba mounted.
  int _genCarga = 0;

  /// 1.34 Campo 2 (P-7): la Nómina gana el gesto de
  /// bajar-para-actualizar (no lo tenía): alcance de
  /// pagos con la regla de Jc (fresco = solo local) y
  /// relectura. El botón ⟳ de la barra hace lo mismo.
  Future<void> _actualizarNomina() async {
    var bajoCambios = true;
    try {
      await refrescoScopeIron('pagos');
    } catch (_) {
      // Sin red: se relee lo local igualmente, pero se DICE
      // (GES-203 A-10: el fallo de red se tragaba y la
      // pantalla releía lo local como si hubiera bajado).
      bajoCambios = false;
    }
    if (!bajoCambios && mounted) {
      mostrarSnack(context,
          'Sin conexión: se muestran los datos guardados de '
          'este teléfono.',
          significado: SignificadoChip.alerta);
    }
    // 1.50 A9e-13: el mounted se guarda ANTES de releer —
    // si la pantalla murió durante el refresco, no se
    // carga sobre un estado desmontado.
    if (!mounted) return;
    await _cargar();
  }

  /// P-GES-31: cuántas ventas de servicio de [persona] viven
  /// aún solo en la cola de este teléfono (la foto espejo+
  /// cola de FB-14, atribuidas a ella y sin espejar). null
  /// si la lectura FALLA: «no se pudo comprobar» jamás se
  /// convierte en «cero pendientes» (GES-204 A-07).
  Future<int?> _contarVentasSinSubir(
      ({String id, int? telegramId, String nombre}) persona,
      {List<Map<String, dynamic>>? espejoPre,
      List<Map<String, dynamic>>? opsPre}) async {
    final tidPersona = persona.telegramId;
    // 20×20 T2 · S08-01: sin telegramId no hay atribución
    // posible de la cola (las ops se atribuyen por
    // telegramId): eso es «no comprobado», no «cero» —
    // el 0 que devolvía aquí convertía lo no comprobable
    // en «cero pendientes» contra el contrato de arriba,
    // y liquidar procedía como si se hubiera comprobado.
    if (tidPersona == null) return null;
    try {
      // 1.49 (A9e-02): la carga precarga espejo y cola UNA
      // vez y los pasa (antes se releían enteros por cada
      // persona del bucle). Sin precarga (el diálogo de
      // liquidar) se leen frescos, como siempre.
      final espejoVentas = espejoPre ??
          await LocalDb.instance.allMirror('servicio_ventas');
      return servicios_lib.ventasEnColaDeEntrenador(
        ops: opsPre ?? await servicios_lib.opsPendientesServicios(),
        uuidsEspejo: {
          for (final v in espejoVentas) '${v['op_uuid'] ?? ''}',
        },
        telegramId: tidPersona,
        tidSesion: AuthService().telegramId,
      );
    } catch (_) {
      return null;
    }
  }

  Future<void> _cargar() async {
    final gen = ++_genCarga;
    // (Yunque R2-X1) red de seguridad: la bandera baja
    // SIEMPRE (y el fallo queda en bitácora), también si una lectura local lanza a mitad
    // (spinner eterno: la clase de la ficha 2026-11-02);
    // solo baja la generación vigente (M2-A A4 intacta).
    try {
      await _cargarDatos(gen);
    } catch (e) {
      // El error NO se traga: queda en bitácora
      // (la clase nació de fallos mudos).
      AppLog.error('ui', 'carga_fallo', d: '$e');
      // (136-802) y se pinta como error con reintento.
      if (mounted && gen == _genCarga) {
        setState(() => _errorCarga = mensajeErrorAmable(e));
      }
    } finally {
      if (mounted && gen == _genCarga && _cargando) {
        setState(() => _cargando = false);
      }
    }
  }

  Future<void> _cargarDatos(int gen) async {
    setState(() => _cargando = true);
    // 1.41 (G41): el mes cargado es el SELECCIONADO en la
    // cabecera (o el en curso si aún no se eligió otro):
    // toda la foto del mes (pre-cálculo, bonos, libro,
    // liquidadas) ya era por-mes; solo faltaba pedírsela
    // de otro mes.
    final pref = _prefSel.isNotEmpty
        ? _prefSel
        : NominaCalc.prefMesActual(); // YYYY-MM
    _prefCargado = pref;
    // Misma fuente que "Pagos realizados": clientes únicos con pago
    // este mes. v1.4.0: cálculo compartido en NominaCalc (lo usan
    // también el home y el pre-cálculo; no pueden divergir).
    // Primero se sirve la caché del pre-cálculo (apertura instantánea);
    // si su huella quedó vieja, se recalcula en segundo plano y la
    // pantalla se refresca sola cuando termina.
    final cache = await NominaPrecalc.instance.leer(pref);
    final desdeCache = cache != null && cache.fresco;
    // Solo se compone dinero con una base FRESCA: si la caché está
    // vieja se espera el recálculo (asegurar) en vez de mostrar una
    // nómina provisional calculada con la cifra anterior
    // (auditoría del código, terra). Con caché fresca la apertura
    // sigue siendo instantánea, que es el objetivo del pre-cálculo.
    final clientesPagados = desdeCache
        ? cache.clientes
        : await NominaPrecalc.instance.asegurarSeguro(pref);
    // 1.39 (Argón M5-02, BLOQUEANTE): null = la lectura del
    // conteo FALLÓ (no es «nadie pagó»): no se compone
    // ninguna cifra — el error sube a _cargar, que pinta
    // EstadoError con reintento, en vez del «0 clientes ·
    // NETO: 0» mudo de antes.
    if (clientesPagados == null) {
      throw StateError(
          'No se pudo leer el conteo de clientes que pagaron '
          'el mes.');
    }
    // 1.49 (A9e-03): la generación se comprueba TAMBIÉN
    // entre awaits, no solo al final: una carga vieja no
    // sigue componiendo fotos que nadie va a pintar.
    if (!mounted || gen != _genCarga) return;
    if (mounted) {
      // La pantalla pudo cerrarse durante los awaits que
      // siguen: la guarda previa al setState está más abajo
      // (auditoría, terra).
      // Fase A 2026-10-25 (A4) + 1.23 (B3 Paso 3, delta del
      // panel): la migración de bonos legados desde prefs y la
      // lectura del mes viven en nomina_foto.dart
      // (leerBonosMesConMigracion), compartidas con el Panel
      // del dueño — el panel leía los bonos SIN migrar y su
      // neto podía omitir un bono legado que esta pantalla sí
      // incorporaba al abrirla.
      final bonos = await leerBonosMesConMigracion(pref);
      // 1.23 (B3 Paso 3b): el ensamblado de componentes del
      // mes (tarifa, comisiones, personas, libro de adelantos,
      // liquidadas y confirmaciones) vive en nomina_foto.dart,
      // compartido con la tarjeta de nómina del Panel del
      // dueño: una sola foto, dos pantallas. Aquí quedan el
      // conteo del pre-cálculo y el estado de la UI; los bonos
      // llegan de leerBonosMesConMigracion (arriba).
      final foto = await fotoNominaMes(pref);
      // A9e-03: chequeo intermedio tras la foto del mes.
      if (!mounted || gen != _genCarga) return;
      // 1.32 (H-DIN-1, cerrojo (b)): la foto de liquidación de
      // cada entrenador liquidado (espejo u op local), leída
      // con la carga para que la tarjeta pinte las cifras
      // congeladas al liquidar.
      final fotosLiq = <String, Map<String, dynamic>?>{};
      for (final e in foto.liquidadas.entries) {
        // M08-03: «liquidada» para la foto congelada =
        // cualquier estado distinto de noLiquidada; el
        // matiz confirmada/pendienteSync viaja aparte.
        if (e.value == EstadoLiquidacionNomina.noLiquidada) {
          continue;
        }
        final persona = foto.personas[e.key];
        if (persona == null) continue;
        fotosLiq[e.key] =
            await AdelantosService.instance.snapshotNomina(
          pref,
          entrenadorId: persona.id,
          telegramId: persona.telegramId,
        );
      }
      // 1.39 (G-A-26) + 20×20 T5 · M08-03: el respaldo real
      // ya viene clasificado EN la foto; no se relee por
      // persona (la segunda lectura podía discrepar de la
      // foto que se está pintando).
      final pendientesSync = <String, bool>{
        for (final e in foto.liquidadas.entries)
          if (e.value != EstadoLiquidacionNomina.noLiquidada)
            e.key: e.value == EstadoLiquidacionNomina.pendienteSync,
      };
      // P-GES-31: el conteo de ventas sin subir por persona,
      // con la carga (alimenta el aviso fijo de la tarjeta y
      // no solo el diálogo de liquidar). Un fallo de lectura
      // queda null: «no comprobado», nunca cero.
      final ventasSinSubir = <String, int?>{};
      // A9e-02: espejo y cola se leen una sola vez para
      // todas las personas (un fallo deja cada conteo en
      // su lectura propia, que devuelve null al fallar).
      List<Map<String, dynamic>>? espejoVentasPre;
      List<Map<String, dynamic>>? opsServiciosPre;
      try {
        espejoVentasPre =
            await LocalDb.instance.allMirror('servicio_ventas');
        opsServiciosPre =
            await servicios_lib.opsPendientesServicios();
      } catch (_) {
        espejoVentasPre = null;
        opsServiciosPre = null;
      }
      for (final e in foto.personas.entries) {
        ventasSinSubir[e.key] = await _contarVentasSinSubir(e.value,
            espejoPre: espejoVentasPre, opsPre: opsServiciosPre);
      }
      // 1.41 (G41): el conteo del banner de solicitudes
      // (solo dueño; el espejo es la misma fuente que la
      // pantalla de solicitudes) y el progreso del cierre
      // para el badge de su puerta. Un fallo de cualquiera
      // de las dos lecturas deja su pieza sin nacer — nunca
      // un número inventado.
      var solicitudesPendientes = 0;
      var solicitudesFallo = false;
      if (AuthService().isOwner) {
        try {
          final filas = await LocalDb.instance
              .allMirror('solicitudes_adelanto');
          solicitudesPendientes = filas
              .where((f) => SolicitudAdelanto.fromMirror(f).pendiente)
              .length;
        } catch (e) {
          // 1.50 (A9e-18): antes el catch mudo dejaba el
          // conteo en 0 y el dueño no se enteraba de los
          // adelantos por resolver: fallo registrado y
          // declarado en pantalla (patrón de Mi Nómina).
          solicitudesFallo = true;
          AppLog.error('nomina', 'solicitudes_lectura_fallo',
              d: '$e');
        }
      }
      // 1.41 (G41): la cobertura del mes cargado para la
      // línea secundaria de la banda («Con el mes pagado»),
      // desde el snapshot vigente del espejo de clientes.
      // Un fallo de lectura deja la línea sin nacer — nunca
      // un número inventado (mismo patrón que el banner de
      // solicitudes de arriba).
      int? conMesPagado;
      try {
        final filasClientes =
            await LocalDb.instance.allMirror('clientes');
        conMesPagado =
            NominaCalc.conteoConMesPagado(filasClientes, pref);
      } catch (_) {}
      // La puerta del cierre apunta al mes que se estaría
      // cerrando: el seleccionado si es pasado; si se está
      // en el mes en curso, el anterior (el cerrable).
      final prefCierre = pref == NominaCalc.prefMesActual()
          ? cierre_logica.prefMesAnterior()
          : pref;
      ({int verificados, int total})? cierreProgreso;
      // N141-01-01: si el mes del cierre ES el cargado (un
      // mes pasado), su constancia de cierre alimenta el
      // solo lectura de la pantalla.
      var mesMarcadoCerrado = false;
      try {
        final estadoCierre =
            await cierre_logica.evaluarCierreMes(prefCierre);
        cierreProgreso = (
          verificados: estadoCierre.verificados,
          total: estadoCierre.pasos.length,
        );
        if (prefCierre == pref) {
          mesMarcadoCerrado = estadoCierre.cerradoEn != null ||
              estadoCierre.constanciaInvalida;
        }
      } catch (_) {}
      // #7 (Argón nómina): el doble chequeo era redundante.
      // (M2-A A4) y si una carga más nueva ya arrancó, esta
      // foto vieja no pisa su estado.
      if (!mounted || gen != _genCarga) return;
      setState(() {
        _comisionDosis = foto.comisionDosis;
        _personasAdelantos = foto.personas;
        _libroMes = foto.libroMes;
        _eventosAdelantos = foto.eventosPorEnt;
        // M08-03: la UI conserva su vista bool DERIVADA
        // del estado real de la foto (marcada = confirmada
        // o solo en cola); el matiz vive en
        // _nominaPendienteSyncMes, no se pierde.
        _nominaLiquidadaMes = {
          for (final e in foto.liquidadas.entries)
            e.key: e.value != EstadoLiquidacionNomina.noLiquidada,
        };
        _mesMarcadoCerrado = mesMarcadoCerrado;
        _nominaPendienteSyncMes = pendientesSync;
        _ventasSinSubirMes = ventasSinSubir;
        _fotosLiquidadas = fotosLiq;
        _confirmacionMes = foto.confirmaciones;
        _clientesPagados = clientesPagados;
        _conMesPagado = conMesPagado;
        _bonos = bonos;
        _tarifa = foto.tarifa.toDouble();
        _solicitudesPendientes = solicitudesPendientes;
        _solicitudesFallo = solicitudesFallo;
        _prefCierre = prefCierre;
        _cierreProgreso = cierreProgreso;
        _actualizadoEtiqueta = _etiquetaActualizado(desdeCache
            ? cache.calculadoEn
            : ahoraHabana().toIso8601String());
        _errorCarga = null;
        _cargando = false;
      });
    }
  }

  /// 1.28 (M3-C3): la foto del cierre de mes como imagen con
  /// marca. Las filas salen del MISMO estado que pinta la
  /// pantalla (la foto única por entrenador: base, bono,
  /// comisión, adelantos, deuda y neto por totalVivo), así
  /// que la imagen nunca discrepa de lo que el dueño está
  /// viendo. Se captura con RepaintBoundary y se comparte
  /// como PNG.
  /// 1.36 CAMPO C-2: con [solo] (la clave del entrenador)
  /// la foto lleva SOLO su fila — misma marca y formato,
  /// el total pasa a ser su neto — para enviársela en
  /// particular sin enseñar el neto del otro (privacidad).
  /// Entradas: el botón «Compartir su foto» de su tarjeta
  /// en esta pantalla y los «Solo <nombre>» de la vista
  /// conjunta. Sin [solo], la conjunta de siempre.
  // 1.50 (A9e-19): guarda de preparación de la foto de
  // cierre — sin ella, un doble toque apilaba dos diálogos
  // y un fallo a mitad de la preparación escapaba sin red.
  bool _preparandoFotoCierre = false;

  /// 20×20 T3 · S08-03: el salto «Solo …» desde la vista
  /// conjunta — la conjunta aún sostiene la guarda
  /// mientras se cierra, así que se ESPERA a que la
  /// libere (acotado) antes de pedir la individual. La
  /// llamada inmediata de antes caía en la guarda y la
  /// foto individual moría en silencio.
  Future<void> _mostrarFotoCierreTrasCierre(String solo) async {
    var esperas = 0;
    while (_preparandoFotoCierre && esperas < 40) {
      await Future<void>.delayed(const Duration(milliseconds: 50));
      esperas++;
    }
    if (!mounted) return;
    if (_preparandoFotoCierre) {
      mostrarSnack(context,
          'La foto del cierre aún se está preparando: '
          'inténtalo en un momento.',
          significado: SignificadoChip.alerta);
      return;
    }
    await _mostrarFotoCierre(solo: solo);
  }

  Future<void> _mostrarFotoCierre({String? solo}) async {
    if (_preparandoFotoCierre) return;
    _preparandoFotoCierre = true;
    try {
      await _mostrarFotoCierreInterno(solo: solo);
    } catch (e) {
      AppLog.error('nomina', 'foto_cierre_fallo', d: '$e');
      if (mounted) {
        mostrarSnack(context,
            'No se pudo preparar la foto del cierre: '
            'inténtalo de nuevo.',
            significado: SignificadoChip.error);
      }
    } finally {
      _preparandoFotoCierre = false;
    }
  }

  Future<void> _mostrarFotoCierreInterno({String? solo}) async {
    final base = _clientesPagados * _tarifa;
    final porEnt = <String, FilaCierreNomina>{};
    // Yunque R5-M8-1/M8-6 + UI136-13: el mes de la foto es
    // el mes CARGADO en pantalla (_prefCargado, fijado por
    // _cargarDatos), no el reloj de este instante: cruzar
    // la medianoche del cambio de mes con la pantalla
    // abierta ya no rotula los datos del mes viejo con el
    // nombre del nuevo. (Hasta UI136-13 el código releía
    // el reloj y este comentario decía lo contrario de lo
    // que el código hacía; si aún no cargó nada, manda el
    // reloj.)
    final prefFoto = _prefCargado.isNotEmpty
        ? _prefCargado
        : NominaCalc.prefMesActual();
    for (final ent in ['duany', 'gabriel']) {
      final persona = _personasAdelantos[ent];
      if (persona == null) continue;
      final libro = _libroMes[ent];
      final liquidada = _nominaLiquidadaMes[ent] ?? false;
      // 1.49 (A9e-07): el ensamblado (vivo u override de
      // la foto) sale de NominaCalc.filaViva; aquí solo se
      // resuelve la foto cuando el mes está liquidado.
      ({
        double? base,
        double? tarifa,
        double bonos,
        double comisiones,
        double adelantos,
        double deudaEntrante,
        double? neto,
      })? imp;
      if (liquidada) {
        // Yunque R5-M8-1 (ALTA): un mes ya liquidado manda
        // por su FOTO de liquidación (regla N-5), no por el
        // cálculo vivo: si la tarifa cambió tras liquidar,
        // la imagen ya no dice «✓ Liquidada» con un neto
        // distinto del que se pagó. Sin snapshot legible se
        // conserva el cálculo vivo (no se inventa la foto).
        // 1.32 (H-DIN-1): la extracción pasa por
        // importesDeFotoLiquidacion — una foto que existe
        // pero trae los importes en NULL (las filas legadas
        // del servidor) ya NO se convierte en una foto de
        // ceros con `?? 0`: sin importes no hay foto y manda
        // el cálculo vivo, igual que sin snapshot.
        final snap = await AdelantosService.instance.snapshotNomina(
          prefFoto,
          entrenadorId: persona.id,
          telegramId: persona.telegramId,
        );
        imp = AdelantosService.importesDeFotoLiquidacion(snap);
      }
      final fila = NominaCalc.filaViva(
        base: base,
        bonos: _bonos,
        ent: ent,
        comision: _comisionDosis[ent]?.total ?? 0,
        adelantos: libro?.adelantos,
        deudaEntrante: libro?.deudaEntrante,
        foto: imp,
      );
      porEnt[ent] = FilaCierreNomina(
        nombre: persona.nombre,
        base: fila.base,
        bono: fila.bono,
        comision: fila.comision,
        adelantos: fila.adelantos,
        deuda: fila.deudaEntrante,
        neto: fila.total,
        liquidada: liquidada,
        // 1.39 (Argón M5-10): el sello de la imagen honra
        // el estado de sync ya calculado para el mes.
        pendienteSync: _nominaPendienteSyncMes[ent] ?? false,
      );
    }
    // 1.36 CAMPO C-2: la individual se queda con la fila
    // del entrenador pedido; la conjunta, con todas.
    final filas = solo == null
        ? porEnt.values.toList()
        : [if (porEnt[solo] != null) porEnt[solo]!];
    if (filas.isEmpty) {
      if (mounted) {
        mostrarSnack(context, 'Aún no hay nómina que fotografiar.');
      }
      return;
    }
    final ahora = ahoraHabana();
    final mesEtiqueta = '${_nombreMes(int.parse(prefFoto.substring(5, 7)))}'
        ' de ${prefFoto.substring(0, 4)}';
    final boundaryKey = GlobalKey();
    var compartiendoFoto = false;
    // El messenger se captura ANTES del diálogo (el patrón
    // del login): el aviso de fallo al compartir no depende
    // del contexto de la pantalla tras los awaits.
    if (!mounted) return;
    final messengerFoto = ScaffoldMessenger.of(context);
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        // 20×20 T2 · S08-04: la foto es la protagonista —
        // el diálogo va a ancho casi completo (los insets
        // y el padding por defecto de AlertDialog le
        // comían ~128 dp a una imagen que existe para
        // leerse y compartirse).
        insetPadding: const EdgeInsets.symmetric(
            horizontal: AppEspacio.md, vertical: AppEspacio.lg),
        contentPadding: const EdgeInsets.fromLTRB(
            AppEspacio.md, AppEspacio.sm, AppEspacio.md, 0),
        title: Text(solo == null
            ? 'Foto del cierre de mes'
            : 'Foto de ${filas.first.nombre}'),
        content: SingleChildScrollView(
          child: RepaintBoundary(
            key: boundaryKey,
            child: ImagenCierreNomina(
              mesEtiqueta: mesEtiqueta,
              filas: filas,
              individual: solo != null,
              generadoEtiqueta: 'Generada el ${ahora.day} de '
                  '${_nombreMes(ahora.month).toLowerCase()} de '
                  '${ahora.year} · Iron Body Gym',
            ),
          ),
        ),
        actions: [
          // 1.36 CAMPO C-2: desde la vista conjunta, saltar
          // a la foto de un solo entrenador sin volver a la
          // pantalla (el otro sitio es su tarjeta).
          // S08-04: los «Solo …» van PLEGADOS en un menú —
          // como botones sueltos eran una acción por
          // entrenador junto a Cerrar y Compartir, y la
          // fila de acciones se comía el diálogo.
          if (solo == null && porEnt.isNotEmpty)
            PopupMenuButton<String>(
              tooltip: 'Foto de un solo entrenador',
              child: Padding(
                padding: const EdgeInsets.symmetric(
                    horizontal: AppEspacio.sm,
                    vertical: AppEspacio.xs),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text('Solo uno',
                        style: TextStyle(
                            color: Theme.of(ctx).colorScheme.primary)),
                    Icon(Icons.arrow_drop_down_rounded,
                        size: 20,
                        color: Theme.of(ctx).colorScheme.primary),
                  ],
                ),
              ),
              onSelected: (k) {
                Navigator.of(ctx).pop();
                // 20×20 T3 · S08-03: por la vía que
                // espera a que la conjunta libere la
                // guarda (ver _mostrarFotoCierreTrasCierre).
                _mostrarFotoCierreTrasCierre(k);
              },
              itemBuilder: (ctx) => [
                for (final e in porEnt.entries)
                  PopupMenuItem<String>(
                    value: e.key,
                    child: Text('Solo ${e.value.nombre}'),
                  ),
              ],
            ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Cerrar'),
          ),
          // Yunque R5-M8-4: guarda anti-doble-toque (el
          // patrón de confirmacion_cobro): dos toques no
          // escriben dos veces sobre el mismo archivo ni
          // abren dos hojas de compartir.
          StatefulBuilder(
            builder: (ctx, setLocal) => FilledButton.icon(
              icon: const Icon(Icons.share_rounded, size: 18),
              label: const Text('Compartir imagen'),
              onPressed: compartiendoFoto
                  ? null
                  : () async {
                      setLocal(() => compartiendoFoto = true);
                      try {
                        final boundary = boundaryKey.currentContext!
                            .findRenderObject() as RenderRepaintBoundary;
                        final imagen =
                            await boundary.toImage(pixelRatio: 3.0);
                        // 1.49 (A9e-11): dispose de la imagen
                        // nativa y limpieza del PNG temporal
                        // tras compartir (antes ambos quedaban:
                        // la imagen sin liberar y un
                        // cierre_nomina_*.png por foto en el
                        // directorio temporal para siempre).
                        final datos = await imagen
                            .toByteData(
                                format: ui.ImageByteFormat.png)
                            .whenComplete(imagen.dispose);
                        // R5-M8-5: PNG nulo = error visible,
                        // no retorno mudo.
                        if (datos == null) throw 'sin imagen';
                        final dir = await getTemporaryDirectory();
                        final f = await File(
                                '${dir.path}/cierre_nomina_'
                                '$prefFoto'
                                '${solo == null ? '' : '_$solo'}.png')
                            .writeAsBytes(datos.buffer.asUint8List());
                        try {
                          await Share.shareXFiles([XFile(f.path)],
                            text: solo == null
                                ? 'Cierre de nómina · $mesEtiqueta · '
                                    'Iron Body Gym\n'
                                    // R5-M8-3: es un mensaje que
                                    // compone el sistema: lleva la
                                    // línea oficial de cierre.
                                    '$lineaMensajeAutomatico'
                                : 'Cierre de nómina de '
                                    '${filas.first.nombre} · '
                                    '$mesEtiqueta · Iron Body Gym\n'
                                    '$lineaMensajeAutomatico');
                        } finally {
                          try {
                            await f.delete();
                          } catch (_) {}
                        }
                      } catch (_) {
                        mostrarSnackEnMessenger(messengerFoto,
                            'No se pudo compartir la imagen',
                            significado: SignificadoChip.error);
                      } finally {
                        if (ctx.mounted) {
                          setLocal(() => compartiendoFoto = false);
                        }
                      }
                    },
            ),
          ),
        ],
      ),
    );
  }

  /// "20 de octubre, 12:40" a partir de un ISO guardado por el
  /// pre-cálculo. Si el ISO no parsea, devuelve el texto tal cual.
  String _etiquetaActualizado(String iso) {
    final d = DateTime.tryParse(iso);
    if (d == null) return iso;
    final hh = d.hour.toString().padLeft(2, '0');
    final mm = d.minute.toString().padLeft(2, '0');
    return '${d.day} de ${_nombreMes(d.month).toLowerCase()}, $hh:$mm';
  }

  // 1.49 (A9e-07): los envoltorios _bonoPara/_bonoSoloAmbos
  // de esta pantalla desaparecen: la selección del bono
  // (por entrenador o solo 'ambos' para la vista 'mi')
  // vive en NominaCalc.filaViva, su único consumidor.

  /// (1.30 D4 · UI130-12) Guarda el bono que trae la hoja
  /// [HojaAgregarBono] ya validado y capturado por ella (la
  /// captura síncrona anti-doble-toque de la Pasada 2 de
  /// Argón vive ahora en la hoja, dueña de los campos).
  /// Aquí queda la operación, con las mismas guardas
  /// (dueño, _operando, mes liquidado N-6), el mismo
  /// servicio y los mismos mensajes que tenía el
  /// formulario en línea. Devuelve si el bono quedó
  /// agregado, para que la hoja sepa si puede cerrarse.
  Future<bool> _agregarBonoDesdeHoja({
    required String entrenador,
    required double monto,
    required String nota,
    // 1.50 A9a-23: uuid del intento de la hoja.
    String? tokenIntento,
  }) async {
    // Ronda 17 M4-H1: agregar bonos es solo del dueño
    // (la UI ya oculta el botón; esto cubre pantalla abierta
    // con cambio de sesión).
    if (!AuthService().isOwner) {
      if (mounted) {
        mostrarSnack(context, 'Solo el dueño puede agregar bonos.',
            significado: SignificadoChip.alerta);
      }
      return false;
    }
    if (_operando) return false;
    // P-GES-32 (GES-203 A-08): la guarda de solo lectura se
    // REVALIDA aquí, al ejecutar — eliminar bonos ya la
    // tenía y agregar no: con la hoja abierta sobre un mes
    // que se cerró, el bono entraba igual.
    if (_soloLectura) {
      if (mounted) {
        mostrarSnack(context,
            'Este mes está en solo lectura: no se pueden agregar bonos.',
            significado: SignificadoChip.alerta);
      }
      return false;
    }
    _operando = true;
    // Panel Zen pieza 1 (MEDIO): la guarda se libera en
    // finally: si agregar o la relectura lanzan (BD/encolado),
    // _operando no puede quedar pegado bloqueando la pantalla.
    try {
      // Fase A 2026-10-25 (A4): el bono se guarda sincronizado
      // (espejo + op), no en SharedPreferences.
      // 1.39 (Argón M5-12): el mes cargado, no el del reloj.
      final pref = _prefVigente;
      // N-6 (1.22): un mes ya liquidado no admite bonos: el bono
      // descuadraría la foto de liquidación y el Dashboard.
      // P-GES-32: los objetivos salen de la foto de personas,
      // no de la lista fija de dos nombres.
      final objetivosBono = entrenador == 'ambos'
          ? _personasAdelantos.keys.toList()
          : [entrenador];
      if (objetivosBono.any((c) => _nominaLiquidadaMes[c] == true)) {
        mostrarSnack(context,
            'La nómina de este mes ya está liquidada: no se pueden agregar bonos',
            significado: SignificadoChip.alerta);
        return false;
      }
      // P-GES-32 (GES-203 A-05/B-06): la ESCRITURA va
      // separada de la RELECTURA — si el bono se guardó y
      // falla leer la lista, el aviso ya NO dice «no se
      // pudo agregar» (eso invitaba a reintentar y el bono
      // se duplicaba): se dice que quedó agregado y que la
      // lista no se pudo recargar, y la hoja se cierra.
      try {
        await BonosNominaService.instance.agregar(
          mes: pref,
          entrenador: entrenador,
          monto: monto,
          nota: nota,
          // 1.50 A9a-23: el reintento del intento reusa
          // el bono_uuid; el servidor deduplica por él.
          bonoUuid: tokenIntento,
        );
      } catch (e) {
        // 1.36 H-B3 (136-801): el fallo del servicio se VE
        // (antes subía sin snack y la hoja se cerraba como
        // si el bono hubiera quedado).
        AppLog.error('nomina', 'agregar_bono_fallo', d: '$e');
        if (mounted) {
          mostrarSnack(context,
              'No se pudo agregar el bono: ${mensajeErrorAmable(e)}',
              significado: SignificadoChip.error);
        }
        return false;
      }
      try {
        final actualizados =
            await BonosNominaService.instance.leerBonos(pref);
        if (!mounted) return true;
        setState(() {
          _bonos = actualizados;
        });
        mostrarSnack(context, 'Bono agregado',
            significado: SignificadoChip.exito);
      } catch (e) {
        AppLog.error('nomina', 'agregar_bono_relectura_fallo',
            d: '$e');
        if (mounted) {
          mostrarSnack(context,
              'Bono agregado. No se pudo recargar la lista: '
              'baja para actualizar y lo verás.',
              significado: SignificadoChip.alerta);
        }
      }
      return true;
    } finally {
      _operando = false;
    }
  }

  /// (1.30 D4 · UI130-12) Abre la hoja de agregar bono
  /// (patrón de HojaLiquidar: hoja con estado propio que
  /// compone HojaAccion y se abre directa).
  /// 1.41 (G41): [entrenadorInicial] preselecciona el
  /// destino cuando la hoja se abre desde el acordeón de
  /// un entrenador; sin él nace en «Ambos», como siempre.
  Future<void> _abrirHojaAgregarBono(BuildContext context,
      {String? entrenadorInicial}) async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (_) => HojaAgregarBono(
        alGuardar: _agregarBonoDesdeHoja,
        entrenadorInicial: entrenadorInicial,
        // P-GES-32 (GES-205 A-09): los destinos salen de la
        // foto de personas del mes, no de dos nombres
        // escritos a mano en la hoja.
        destinos: [
          for (final e in _personasAdelantos.entries)
            (valor: e.key, etiqueta: e.value.nombre),
        ],
      ),
    );
  }

  Future<void> _eliminarBono(String id) async {
    // Ronda 17 M4-H1: eliminar bonos es solo del dueño.
    if (!AuthService().isOwner) return;
    // N-7 (1.22): guarda anti-doble toque (no la tenía).
    if (_operando) return;
    // 1.41 (G41): en un mes pasado cerrado (solo lectura)
    // tampoco se eliminan bonos (el botón ya nace
    // deshabilitado; esto cubre cualquier otra vía).
    if (_soloLectura) return;
    // P-GES-32 (GES-204 A-14): un id nulo o vacío jamás se
    // envía como la cadena «null» contra el servicio.
    if (id.trim().isEmpty || id == 'null') return;
    // N-6 (1.22): tampoco se eliminan bonos de un mes ya
    // liquidado (misma foto que no se debe reescribir).
    final fila = _bonos.where((b) => '${b['id']}' == id).firstOrNull;
    // P-GES-32 (GES-203 A-06): si la fila ya no está en la
    // lista NO se asume destino «ambos» ni se procede: se
    // dice y se sale (antes se eliminaba a ciegas contra
    // un destino inventado).
    if (fila == null) {
      mostrarSnack(context,
          'Ese bono ya no está en la lista: recarga la pantalla.',
          significado: SignificadoChip.alerta);
      return;
    }
    final entBono = '${fila['entrenador'] ?? 'ambos'}';
    final objetivosBono = entBono == 'ambos'
        ? _personasAdelantos.keys.toList()
        : [entBono];
    if (objetivosBono.any((c) => _nominaLiquidadaMes[c] == true)) {
      mostrarSnack(context,
          'La nómina de este mes ya está liquidada: no se pueden eliminar bonos',
          significado: SignificadoChip.alerta);
      return;
    }
    // P-GES-32 (GES-203 A-06): eliminar un bono se confirma
    // NOMBRANDO importe y destino (y la nota si la trae):
    // dinero no se borra con un toque mudo.
    final montoFila = (fila['monto'] as num?)?.toDouble() ?? 0;
    final notaFila = '${fila['nota'] ?? ''}';
    final confirma = await DialogoApp.confirmar(
      context,
      titulo: '¿Eliminar este bono?',
      mensaje: 'Se elimina el bono de '
          '${fmtMonto(montoFila)} CUP para '
          '${_nombreDestino(entBono)}'
          '${notaFila.isNotEmpty ? ' («$notaFila»)' : ''}. '
          'El neto de su nómina cambia al momento.',
      aceptar: 'Sí, eliminar',
      peligro: true,
    );
    if (confirma != true || !mounted) return;
    _operando = true;
    // Panel Zen pieza 1 (MEDIO): guarda liberada en finally.
    try {
      // 1.39 (Argón M5-13a): una fila RECHAZADA no tiene
      // espejo que borrar: se descarta su op muerta en vez
      // de encolar un eliminar contra un uuid inexistente.
      // P-GES-32: escritura separada de relectura, como al
      // agregar — si se eliminó y falla la lista, el aviso
      // no dice «no se pudo eliminar».
      try {
        if (fila['rechazado'] == true) {
          await BonosNominaService.instance.descartarRechazado(id);
        } else {
          // Fase A 2026-10-25 (A4): encola la eliminación; la
          // lectura fusionada lo oculta al instante.
          await BonosNominaService.instance.eliminar(id);
        }
      } catch (e) {
        // 1.36 H-B3 (136-801): fallo visible, como al agregar.
        AppLog.error('nomina', 'eliminar_bono_fallo', d: '$e');
        if (mounted) {
          mostrarSnack(context,
              'No se pudo eliminar el bono: ${mensajeErrorAmable(e)}',
              significado: SignificadoChip.error);
        }
        return;
      }
      try {
        final pref = _prefVigente;
        final actualizados =
            await BonosNominaService.instance.leerBonos(pref);
        if (!mounted) return;
        setState(() => _bonos = actualizados);
        mostrarSnack(context, 'Bono eliminado',
            significado: SignificadoChip.exito);
      } catch (e) {
        AppLog.error('nomina', 'eliminar_bono_relectura_fallo',
            d: '$e');
        if (mounted) {
          mostrarSnack(context,
              'Bono eliminado. No se pudo recargar la lista: '
              'baja para actualizar.',
              significado: SignificadoChip.alerta);
        }
      }
    } finally {
      _operando = false;
    }
  }

  // 1.49 (A9e-08): la lista de meses es la compartida
  // de tiempo.dart (nombreMesEs), no una copia local.
  String _nombreMes(int m) => nombreMesEs(m);

  /// Claves de entrenador que esta sesión ve en la
  /// nómina: el dueño, las dos; el entrenador, solo la
  /// suya ('mi' como respaldo si su username no es de un
  /// entrenador conocido). (Ajuste Argón, revisión Paso 1:
  /// antes la vista 'mi' sumaba los bonos de ambos y
  /// duplicaba los bonos marcados 'ambos'.)
  List<String> _clavesEntrenadoresNomina() {
    if (AuthService().isOwner) return const ['duany', 'gabriel'];
    // 1.39 (Argón M5-07): la clave sale de la llave ÚNICA
    // (NominaCalc.claveEntrenador: contains en minúsculas),
    // probada contra el username y, si no resuelve, contra
    // el nombre visible. La comparación literal anterior
    // ('duany'/'gabriel' exactos) dejaba a un entrenador con
    // username con apellido en la vista genérica 'mi', sin
    // sus bonos ni comisiones propios.
    final clave =
        NominaCalc.claveEntrenador(AuthService().username) ??
            NominaCalc.claveEntrenador(AuthService().displayName);
    return [clave ?? 'mi'];
  }

  /// 1.41 (G41): la cabecera UNIFICADA de la sección —
  /// la misma en la pestaña embebida y en la pantalla
  /// suelta: selector de mes a la izquierda y, a la
  /// derecha, la foto conjunta (solo dueño) y el refresco,
  /// siempre en el mismo sitio (FR-08/FR-15). Cambiar de
  /// mes recarga la foto de ESE mes; un mes pasado
  /// cerrado queda en solo lectura (N141-01-01).
  Widget _cabeceraMes(BuildContext context) {
    final esDueno = AuthService().isOwner;
    return Row(
      children: [
        Expanded(
          child: SelectorMes(
            pref: _prefVigente,
            prefMaximo: NominaCalc.prefMesActual(),
            onCambio: (nuevo) {
              if (nuevo == _prefVigente) return;
              setState(() {
                _prefSel = nuevo;
                _cargando = true;
              });
              _cargar();
            },
          ),
        ),
        if (esDueno && !_cargando)
          IconButton(
            icon: const Icon(Icons.image_rounded),
            tooltip: 'Foto del cierre',
            onPressed: () => _mostrarFotoCierre(),
          ),
        IconButton(
          icon: const Icon(Icons.refresh_rounded),
          tooltip: 'Bajar cambios',
          onPressed: _actualizarNomina,
        ),
      ],
    );
  }

  /// El desglose de UN entrenador: cifras vivas o las
  /// de su foto de liquidación, y su neto. Lo consumen
  /// la tarjeta del entrenador y la banda del neto
  /// total (ADJ-SISG-01): UNA sola fórmula
  /// (NominaCalc.totalVivo) para las dos superficies.
  /// 1.32 (H-DIN-1, cerrojo (b) del Corte A): si el mes
  /// está liquidado y su foto trae importes, mandan las
  /// cifras CONGELADAS con las que se pagó, no el
  /// cálculo vivo; foto sin importes (fila legada con
  /// NULLs) → cálculo vivo, como manda N-5.
  // 1.49 (A9e-04): el desglose se memoriza por
  // (entrenador, base) mientras no cambien los insumos
  // de la carga: la banda, las tarjetas y los totales lo
  // pedían varias veces por build, re-ejecutando
  // filaViva en cada llamada.
  final Map<(String, double), DesgloseEntrenadorNomina>
      _desgloseCache = {};
  List<Object?>? _desgloseInsumos;

  DesgloseEntrenadorNomina _desgloseEntrenador(
      String ent, double base) {
    final insumos = <Object?>[
      _comisionDosis,
      _libroMes,
      _nominaLiquidadaMes,
      _fotosLiquidadas,
      _bonos,
    ];
    final previos = _desgloseInsumos;
    if (previos == null ||
        insumos.length != previos.length ||
        insumos.asMap().entries.any(
            (e) => !identical(e.value, previos[e.key]))) {
      _desgloseCache.clear();
      _desgloseInsumos = insumos;
    }
    final clave = (ent, base);
    final enCache = _desgloseCache[clave];
    if (enCache != null) return enCache;
    final res = _calcularDesgloseEntrenador(ent, base);
    _desgloseCache[clave] = res;
    return res;
  }

  DesgloseEntrenadorNomina _calcularDesgloseEntrenador(
      String ent, double base) {
    // 'mi' solo como respaldo si el username no es de un
    // entrenador conocido: en ese caso únicamente los
    // bonos generales ('ambos'), contados UNA sola vez
    // (la rama vive en NominaCalc.filaViva).
    // v1.8.0: la comisión por dosis se suma a la nómina
    // del mes; los adelantos y la deuda arrastrada
    // DESCUENTAN (el exceso queda como deuda, nunca un
    // neto negativo: lo fija totalVivo).
    final comision = _comisionDosis[ent] ?? (dosis: 0, total: 0.0);
    final libro = _libroMes[ent];
    final liquidada = _nominaLiquidadaMes[ent] ?? false;
    final imp = liquidada
        ? AdelantosService.importesDeFotoLiquidacion(
            _fotosLiquidadas[ent])
        : null;
    // 1.14 (M5.1): la fórmula vive en NominaCalc.totalVivo.
    // 1.49 (A9e-07): el ensamblado completo (bono según
    // 'mi', defaults del libro y override de la foto)
    // sale de NominaCalc.filaViva, con los mismos
    // operandos y overrides de siempre.
    final fila = NominaCalc.filaViva(
      base: base,
      bonos: _bonos,
      ent: ent,
      comision: comision.total,
      adelantos: libro?.adelantos,
      deudaEntrante: libro?.deudaEntrante,
      foto: imp,
    );
    return (
      base: fila.base,
      bono: fila.bono,
      comision: fila.comision,
      dosis: comision.dosis,
      adelantos: fila.adelantos,
      deuda: fila.deudaEntrante,
      total: fila.total,
      foto: imp,
    );
  }

  /// 1.41 (G41): la banda protagonista ÚNICA de la
  /// pantalla (absorbe a la antigua tarjeta de resumen):
  /// el NETO TOTAL del mes seleccionado en display, la
  /// base como subtítulo-puerta a la lista de quienes
  /// pagaron ESE mes, y el pie que dice el estado del mes
  /// (proyección si es el en curso; liquidado o solo
  /// lectura si es pasado). Es cifra global: solo se
  /// monta con permiso de cifras (A3: para el dueño es
  /// permanente, sin la condición vieja de sumar a más
  /// de uno).
  Widget _bandaNomina(BuildContext context, double base,
      String proyeccion) {
    var total = 0.0;
    // P-GES-31 (GES-203 A-01/B-02): la banda SEPARA lo ya
    // liquidado (congelado) de lo que sigue en cálculo
    // (vivo): un solo NETO mezclaba los dos conceptos.
    var totalLiquidado = 0.0;
    for (final ent in _clavesEntrenadoresNomina()) {
      final d = _desgloseEntrenador(ent, base);
      total += d.total;
      if (_nominaLiquidadaMes[ent] == true) totalLiquidado += d.total;
    }
    final algunaLiquidada =
        _nominaLiquidadaMes.values.any((v) => v == true);
    // P-GES-31 (GES-203 A-09): UNA sola definición de
    // «todas liquidadas» — la del getter de la pantalla
    // (sobre el mapa completo de personas), no una segunda
    // sobre las claves visibles que podía divergir de la
    // primera con mapas incompletos.
    final todasLiquidadas = _todasLiquidadas;
    final pie = _soloLectura
        ? (todasLiquidadas
            ? 'Mes liquidado · solo lectura'
            : 'Mes pasado · solo lectura')
        : '$proyeccion — no es la cifra final. '
            'El pago se hace el último día del mes.';
    // N141-01-02 (Neon, ALTO confirmado): con TODAS las
    // claves liquidadas, el subtítulo se compone de la
    // FOTO (base y tarifa congeladas al liquidar), no del
    // conteo y la tarifa vivos: la banda enseña el neto
    // congelado y debajo pintaba «N × tarifa de hoy» —
    // dos cifras del mismo mes peleadas en la misma
    // tarjeta (noviembre liquidado a 150 enseñaba la base
    // recalculada a 250 tras el cambio de tarifa). La
    // base de la foto es la base GLOBAL del mes — la
    // misma en la foto de cada entrenador —: se TOMA de
    // la primera foto con importes, no se suma (sumarla
    // la duplicaría). Sin foto legible no se inventa la
    // cifra: queda el cálculo vivo, como manda N-5 para
    // el propio neto.
    var textoBase = 'Base: $_clientesPagados '
        '${_clientesPagados == 1 ? 'pagado' : 'pagados'} × '
        '${fmtMonto(_tarifa)} CUP = ${fmtMonto(base)} CUP';
    // 20×20 T2 · S08-08: la cifra que la línea de base
    // pinta de verdad (la de la foto si el mes está
    // liquidado): la puerta solo nace si es mayor que cero.
    var basePintada = base;
    if (todasLiquidadas) {
      for (final ent in _clavesEntrenadoresNomina()) {
        final imp = _desgloseEntrenador(ent, base).foto;
        if (imp?.base == null) continue;
        final baseFoto = imp!.base!;
        basePintada = baseFoto;
        final tarifaFoto = imp.tarifa;
        if (tarifaFoto != null && tarifaFoto > 0) {
          final conteoFoto = (baseFoto / tarifaFoto).round();
          textoBase = 'Base: $conteoFoto '
              '${conteoFoto == 1 ? 'pagado' : 'pagados'} × '
              '${fmtMonto(tarifaFoto)} CUP = '
              '${fmtMonto(baseFoto)} CUP';
        } else {
          textoBase = 'Base: ${fmtMonto(baseFoto)} CUP';
        }
        break;
      }
    }
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(AppEspacio.lg),
      decoration: BoxDecoration(
        color: AppColores.grafitoTactico,
        borderRadius: BorderRadius.circular(AppRadio.lg),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // P-GES-31 (GES-203 B-02): con UNA sola clave
          // visible la banda es SU neto, no un «total» de
          // uno: el rótulo lo dice («TU NETO»).
          Text(
              _clavesEntrenadoresNomina().length == 1
                  ? 'TU NETO'
                  : 'NETO TOTAL DEL MES',
              style: AppTexto.cabeceraPanel
                  .copyWith(color: AppColores.textoSobreOscuroSuave)),
          const SizedBox(height: AppEspacio.xs),
          Text('${fmtMonto(total)} CUP',
              style: AppTexto.display
                  .copyWith(color: AppColores.naranja)),
          // P-GES-31: el desglose del total cuando conviven
          // una nómina liquidada (congelada) y otra en
          // cálculo (viva): cada parte con su naturaleza.
          if (algunaLiquidada && !todasLiquidadas) ...[
            const SizedBox(height: AppEspacio.xs),
            Text(
              'Ya liquidado: ${fmtMonto(totalLiquidado)} CUP · '
              'En cálculo: ${fmtMonto(total - totalLiquidado)} CUP',
              style: AppTexto.etiqueta.copyWith(
                  color: AppColores.textoSobreOscuroSuave),
            ),
          ],
          // 20×20 T2 · S08-08: con la base en cero la
          // línea no nace y la puerta no lleva a una
          // lista vacía.
          if (basePintada > 0) ...[
            const SizedBox(height: AppEspacio.sm),
            InkWell(
            onTap: () async {
              await Navigator.of(context).push(
                // 1.41 (integración): por RutaIron, la ruta
                // de la casa (136-288) — nada de rutas crudas
                // nuevas fuera de diseno.dart.
                RutaIron(
                    builder: (_) =>
                        PagaronMesScreen(pref: _prefVigente)),
              );
              if (!mounted) return;
              _cargar();
            },
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    textoBase,
                    style: AppTexto.cuerpo.copyWith(
                        color: AppColores.textoSobreOscuro),
                  ),
                ),
                const Icon(Icons.chevron_right_rounded,
                    color: AppColores.textoSobreOscuroSuave),
              ],
            ),
            ),
          ],
          // 1.41 (G41): la cobertura junto a la base, en
          // secundario y en el mismo bloque, para que no se
          // confundan: la base cuenta pagos FECHADOS en el
          // mes; esta línea, clientes CON EL MES PAGADO
          // según su pagado_hasta vigente (sin Cuentas a la
          // Casa). Solo información — no alimenta ningún
          // cálculo de dinero. Si la lectura falló
          // (_conMesPagado null), la línea no nace.
          // 20×20 T2 · S08-08: con el conteo en cero la
          // línea tampoco nace.
          if (_conMesPagado != null && _conMesPagado! > 0) ...[
            const SizedBox(height: AppEspacio.xs),
            Text(
              'Con el mes pagado: $_conMesPagado',
              style: AppTexto.etiqueta.copyWith(
                  color: AppColores.textoSobreOscuroSuave),
            ),
          ],
          const SizedBox(height: AppEspacio.sm),
          Text(
            pie,
            style: AppTexto.etiqueta
                .copyWith(color: AppColores.textoSobreOscuroSuave),
          ),
          Text(
            'Actualizado: $_actualizadoEtiqueta',
            style: AppTexto.etiqueta
                .copyWith(color: AppColores.textoSobreOscuroSuave),
          ),
          // A2 (adjudicación): el historial de liquidaciones
          // se retira como puerta principal pero NO se
          // orfana: desde el estado congelado del mes (hay
          // alguna liquidación) sigue alcanzable aquí, y
          // también desde Administración.
          if (algunaLiquidada)
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                onPressed: () => Navigator.of(context).push(
                  // 1.41 (integración): por RutaIron (136-288).
                  RutaIron(
                      builder: (_) =>
                          const LiquidacionesHistorialScreen()),
                ),
                icon: const Icon(Icons.history_rounded, size: 18),
                label: const Text('Historial de liquidaciones'),
              ),
            ),
        ],
      ),
    );
  }

  /// F3B-15: ¿conviven en la lista una nómina pendiente
  /// con importe y otra del grupo atenuado? Solo entonces
  /// el microtexto de orden aporta (con un solo grupo, el
  /// orden no se nota y declararlo sobra).
  bool _hayMezclaPendientesNomina(double base) {
    var hayPendiente = false, hayResto = false;
    for (final c in _clavesEntrenadoresNomina()) {
      final g = grupoOrdenNomina(
        liquidada: _nominaLiquidadaMes[c] ?? false,
        total: _desgloseEntrenador(c, base).total,
      );
      if (g == 0) {
        hayPendiente = true;
      } else {
        hayResto = true;
      }
    }
    return hayPendiente && hayResto;
  }

  /// F3B-15 (1.48): la tarjeta de progreso del dueño,
  /// bajo el mes fijo: «Liquidadas x de n» y el PENDIENTE
  /// DE PAGAR como héroe (la suma de los netos aún no
  /// liquidados, del desglose compartido — ninguna
  /// fórmula nueva). Solo dueño: es la vista de trabajo
  /// del día de pago.
  Widget _tarjetaProgresoNomina(BuildContext context, double base) {
    final claves = _clavesEntrenadoresNomina();
    final resumen = resumenProgresoNomina(
      claves,
      liquidada: (c) => _nominaLiquidadaMes[c] ?? false,
      totalDe: (c) => _desgloseEntrenador(c, base).total,
    );
    return Tarjeta(
      padding: const EdgeInsets.all(AppEspacio.md),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Liquidadas ${resumen.liquidadas} de ${resumen.total}',
                  style: AppTexto.subtitulo,
                ),
                const SizedBox(height: 2),
                Text(
                  resumen.pendiente > 0
                      ? 'Queda por pagar este mes.'
                      : 'Sin pendientes de pago.',
                  style: AppTexto.secundario,
                ),
              ],
            ),
          ),
          // 20×20 T2 · S08-07: con pendiente cero el bloque
          // de la cifra no se pinta — la izquierda ya dice
          // «Sin pendientes de pago.» y el «0 CUP» grande se
          // contradecía con ese texto.
          if (resumen.pendiente > 0)
            Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Text('Pendiente de pagar',
                    style: AppTexto.secundario),
                Text(
                  '${fmtMonto(resumen.pendiente)} CUP',
                  style: AppTexto.titulo.copyWith(
                      fontWeight: FontWeight.bold,
                      fontFeatures: const [
                        FontFeature.tabularFigures()
                      ]),
                ),
              ],
            ),
        ],
      ),
    );
  }

  /// 1.41 (G41, FR-16): banner condicional de solicitudes
  /// de adelanto por resolver — nace SOLO si hay alguna
  /// pendiente, y su «Revisar» abre la pantalla de
  /// solicitudes sin salir de Nómina.
  Widget _bannerSolicitudes(BuildContext context) {
    return Tarjeta(
      onTap: () async {
        await Navigator.of(context).push(
          // 1.41 (integración): por RutaIron (136-288).
          RutaIron(
              builder: (_) => const SolicitudesAdelantoScreen()),
        );
        if (!mounted) return;
        _cargar();
      },
      child: Row(
        children: [
          IconoModuloBadge.naranja(Icons.request_page_rounded),
          const SizedBox(width: AppEspacio.md),
          Expanded(
            child: Text(
              _solicitudesPendientes == 1
                  ? '1 solicitud de adelanto por revisar'
                  : '$_solicitudesPendientes solicitudes de '
                      'adelanto por revisar',
              style: AppTexto.subtitulo,
            ),
          ),
          const Text('Revisar'),
          const Icon(Icons.chevron_right_rounded),
        ],
      ),
    );
  }

  /// 1.41 (G41, FR-07): la puerta del Cierre de mes baja
  /// al FINAL del scroll: una línea compacta con el badge
  /// de progreso X/6 del mes que se cerraría (el
  /// seleccionado si es pasado; el anterior si se está en
  /// el mes en curso). Deja de ser la tarjeta gigante que
  /// abría la pantalla.
  Widget _puertaCierre(BuildContext context) {
    final progreso = _cierreProgreso;
    // N141-01-07 (Neon, BAJO confirmado): la puerta
    // NOMBRA el mes que el cierre cerraría cuando no es
    // el de la pantalla: mirando el mes en curso, el
    // progreso X/6 y el destino son del mes ANTERIOR
    // (_prefCierre) y el rótulo genérico lo escondía —
    // el chip contaba los pasos de un mes que la tarjeta
    // no nombraba.
    var rotuloCierre = 'Cierre de mes guiado';
    if (_prefCierre.isNotEmpty && _prefCierre != _prefVigente) {
      final nombreCierre = nombreMesDePref(_prefCierre);
      if (nombreCierre.isNotEmpty) {
        rotuloCierre = 'Cierre de mes guiado · '
            '${nombreCierre[0].toUpperCase()}'
            '${nombreCierre.substring(1)}';
      }
    }
    return Tarjeta(
      onTap: () async {
        // (136-776) guarda síncrona: un doble toque no
        // apila dos Cierre de mes.
        if (_operando) return;
        _operando = true;
        try {
          await Navigator.of(context).push(
            RutaIron(
                builder: (_) => CierreMesScreen(
                    prefInicial:
                        _prefCierre.isEmpty ? null : _prefCierre)),
          );
        } finally {
          _operando = false;
        }
        if (!mounted) return;
        _cargar();
      },
      child: Row(
        children: [
          IconoModuloBadge.verde(Icons.event_available_rounded),
          const SizedBox(width: AppEspacio.md),
          Expanded(
            child: Text(rotuloCierre, style: AppTexto.subtitulo),
          ),
          if (progreso != null)
            ChipEstado.semantico(
              texto: '${progreso.verificados}/${progreso.total} pasos',
              significado: progreso.verificados == progreso.total
                  ? SignificadoChip.exito
                  : SignificadoChip.info,
            ),
          const Icon(Icons.chevron_right_rounded),
        ],
      ),
    );
  }

  /// (1.30 D4 · UI130-12) Una tarjeta por entrenador:
  /// base, bonos, comisión, adelantos y deuda en filas
  /// de libro (FilaLibro), el neto protagonista con su
  /// barra de composición (1.25 T25) y, si la persona
  /// tiene libro de adelantos, su sección incrustada
  /// sin cambios (lista, deuda saliente, acuse y
  /// liquidación viven ahí). Las cifras salen de las
  /// mismas fuentes y de la misma fórmula de siempre
  /// (NominaCalc.totalVivo): solo cambia la pintura.
  Widget _tarjetaEntrenadorNomina(
      BuildContext context, String ent, double base) {
    final nombre = ent == 'duany'
        ? 'Duany'
        : ent == 'gabriel'
            ? 'Gabriel'
            : 'Pago por entrenador';
    // Las cifras salen del desglose compartido (la
    // misma fórmula alimenta la banda del neto total).
    final d = _desgloseEntrenador(ent, base);
    final liquidada = _nominaLiquidadaMes[ent] ?? false;
    // 1.41 (G41): las dos mitades del estado unificado de
    // la cabecera — si la liquidación solo consta en la
    // cola de este teléfono y si el acuse ya llegó.
    final pendienteSync = _nominaPendienteSyncMes[ent] ?? false;
    final confEnt = _confirmacionMes[ent];
    final conAcuse = confEnt != null &&
        '${confEnt['confirmada_en'] ?? ''}'.length >= 10;
    final imp = d.foto;
    // P-GES-31: el estado sale de la derivación ÚNICA
    // (derivarEstadoNominaMes): el chip y el rótulo del
    // neto dicen la misma verdad.
    final estadoNomina = derivarEstadoNominaMes(
      liquidada: liquidada,
      pendienteSync: pendienteSync,
      conAcuse: conAcuse,
      tieneFoto: imp != null,
    );
    final baseF = d.base;
    final bonoF = d.bono;
    final comisionF = d.comision;
    final adelantosF = d.adelantos;
    final deudaF = d.deuda;
    final total = d.total;
    final comision = (dosis: d.dosis, total: d.comision);
    // El detalle de la base: de la foto (conteo derivado de
    // su base ÷ su tarifa) o el vivo de siempre.
    final tarifaImp = imp?.tarifa;
    final baseImp = imp?.base;
    final String? detalleBase = imp == null
        ? '$_clientesPagados clientes × '
            '${fmtMonto(_tarifa)} CUP'
        : (tarifaImp != null && tarifaImp > 0 && baseImp != null
            ? '${(baseImp / tarifaImp).round()} clientes × '
                '${fmtMonto(tarifaImp)} CUP'
            : null);
    // Ronda 17 M4-H1: el detalle de la base (conteo ×
    // tarifa) es cifra global: solo con permiso de
    // cifras, como la línea del resumen.
    final verCifras = AuthService().isOwner ||
        PermisosEntrenador().canVerCifras;
    // F3B-15: en la vista del dueño, la tarjeta del grupo
    // atenuado (liquidada o sin importe) baja su peso
    // visual: el día de pago se lee desde las pendientes.
    final atenuada = AuthService().isOwner &&
        grupoOrdenNomina(liquidada: liquidada, total: total) == 1;
    final tarjeta = Tarjeta(
        padding: const EdgeInsets.all(AppEspacio.lg),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child:
                      Text(nombre, style: AppTexto.subtitulo),
                ),
                // 1.41 (G41, FR-17) → P-GES-31 (1.48): el
                // estado se dice UNA sola vez, aquí, con el
                // chip de la derivación única — y SIEMPRE
                // nace, también con la nómina abierta (antes
                // su estado se infería por la AUSENCIA del
                // chip: GES-203 A-18). La verdad de G-A-26
                // se conserva: lo que solo consta en la cola
                // de este teléfono NO se rotula como pagado
                // en el servidor.
                ChipEstado.semantico(
                  texto: rotuloChipEstadoNomina(estadoNomina),
                  significado: significadoEstadoNomina(estadoNomina),
                ),
              ],
            ),
            const SizedBox(height: AppEspacio.sm),
            // 20×20 T2 · S08-15: la fila Base en cero no se
            // pinta, como ya hacían Bonos, Comisión,
            // Adelantos y Deuda con sus guardas.
            if (baseF != 0)
              FilaLibro(
                concepto: 'Base',
                detalle: verCifras ? detalleBase : null,
                monto: '${fmtMonto(baseF)} CUP',
              ),
            if (bonoF != 0)
              FilaLibro(
                concepto: 'Bonos',
                monto:
                    '${bonoF > 0 ? '+' : ''}${fmtMonto(bonoF)} CUP',
                colorMonto: colorCifraNomina(bonoF),
              ),
            if (comisionF != 0)
              FilaLibro(
                concepto: 'Comisión dosis',
                detalle:
                    imp != null ? null : '${comision.dosis} dosis',
                monto: '${comisionF > 0 ? '+' : ''}'
                    '${fmtMonto(comisionF)} CUP',
                colorMonto: colorCifraNomina(comisionF),
              ),
            if (adelantosF != 0)
              // 1.39 (Argón M5-08): adelantos NEGATIVO es una
              // DEVOLUCIÓN (suma), no un descuento: la fila lo
              // nombra y lo pinta a favor; con el «−» fijo se
              // leía «−−500» y en rojo.
              FilaLibro(
                concepto: adelantosF < 0
                    ? 'Devolución de adelanto'
                    : 'Adelantos del mes',
                monto: adelantosF < 0
                    ? '+${fmtMonto(-adelantosF)} CUP'
                    : '−${fmtMonto(adelantosF)} CUP',
                colorMonto: adelantosF < 0
                    ? AppColores.exito
                    : AppColores.error,
              ),
            if (deudaF > 0)
              FilaLibro(
                concepto: 'Deuda anterior',
                monto: '−${fmtMonto(deudaF)} CUP',
                colorMonto: AppColores.error,
              ),
            const Divider(height: 16),
            FilaLibro(
              // 1.39 (G-A-24) → P-GES-31: el concepto dice
              // lo que la cifra ES según el estado derivado
              // — nunca «PAGADO» a secas de una liquidación
              // que aún solo vive en la cola de este
              // teléfono (GES-203 A-02).
              concepto: rotuloNetoEstadoNomina(estadoNomina),
              monto: '${fmtMonto(total)} CUP',
              // SL-5 G07-11: el NETO se asienta contando
              // hasta su cifra (MontoAnimado vía FilaLibro,
              // el mismo mecanismo del «Total base»).
              valorAnimado: total,
              formatoAnimado: (v) => '${fmtMonto(v)} CUP',
              estiloConcepto: AppTexto.subtitulo,
              // 1.41 (G41, FR-01/FR-02): el neto por
              // entrenador baja a subtítulo en negrita — la
              // ÚNICA cifra grande de la pantalla es el
              // NETO TOTAL de la banda.
              estiloMonto: AppTexto.subtitulo
                  .copyWith(color: colorCifraNomina(total)),
            ),
            // 1.41 (G41): la deuda saliente se lee JUNTO al
            // neto, no escondida al pie del pliegue de
            // adelantos: es parte de su posición del mes.
            if ((_libroMes[ent]?.deudaSaliente ?? 0) > 0)
              Padding(
                padding: const EdgeInsets.only(top: AppEspacio.xs),
                child: Text(
                  'Queda una deuda de '
                  '${fmtMonto(_libroMes[ent]!.deudaSaliente)} CUP '
                  'para el mes que viene.',
                  style: AppTexto.metadato
                      .copyWith(color: AppColores.error),
                ),
              ),
            const SizedBox(height: AppEspacio.sm),
            // 1.25 T25: bajo las cifras, la barra de
            // composición (la misma de Mi Nómina): el
            // «por qué» del neto de un vistazo, no solo
            // cuatro numeritos.
            BarraComposicionNomina(
              bruto: baseF + bonoF + comisionF,
              neto: total,
              descuentos: adelantosF + deudaF,
            ),
            // P-GES-31 (GES-204 A-01/B-04): el aviso de
            // comisión pendiente vive FIJO en la tarjeta
            // mientras la nómina está abierta — no solo
            // dentro del diálogo de liquidar, cuando ya se
            // está deslizando. Y si la comprobación falló,
            // la tarjeta lo declara (no pinta un cero).
            if (!liquidada) ...[
              if (_ventasSinSubirMes[ent] == null)
                Padding(
                  padding: const EdgeInsets.only(top: AppEspacio.sm),
                  child: Text(
                    'No se pudo comprobar si quedan ventas de '
                    'servicio sin subir: la comisión de este '
                    'neto podría estar incompleta.',
                    style: AppTexto.metadato.copyWith(
                        color: AppColores.alertaTexto(context)),
                  ),
                )
              else if ((_ventasSinSubirMes[ent] ?? 0) > 0)
                Padding(
                  padding: const EdgeInsets.only(top: AppEspacio.sm),
                  child: Text(
                    'Quedan ${_ventasSinSubirMes[ent]} '
                    'venta${_ventasSinSubirMes[ent] == 1 ? '' : 's'} '
                    'de servicio sin subir en este teléfono: su '
                    'comisión aún no entra en este neto.',
                    style: AppTexto.metadato.copyWith(
                        color: AppColores.alertaTexto(context)),
                  ),
                ),
            ],
            // 1.41 (G41, FR-03): LIQUIDAR a primer nivel en
            // la tarjeta (salió del fondo del pliegue de
            // adelantos): botón primario del dueño, solo
            // con el mes en curso abierto y sin liquidar.
            if (AuthService().isOwner &&
                !liquidada &&
                !_soloLectura &&
                _personasAdelantos.containsKey(ent)) ...[
              const SizedBox(height: AppEspacio.md),
              BotonPrimario(
                texto: 'Liquidar nómina',
                icono: Icons.fact_check_rounded,
                onPressed: () => _liquidarNomina(context, ent),
              ),
            ],
            // 1.36 CAMPO C-2: la foto SOLO de este
            // entrenador, para enviársela en particular
            // sin enseñar el neto del otro (privacidad).
            // Solo el dueño comparte fotos del cierre.
            if (AuthService().isOwner &&
                _personasAdelantos.containsKey(ent)) ...[
              const SizedBox(height: AppEspacio.md),
              Align(
                alignment: Alignment.centerLeft,
                child: BotonSecundario(
                  texto: 'Compartir su foto',
                  icono: Icons.share_rounded,
                  onPressed: () => _mostrarFotoCierre(solo: ent),
                ),
              ),
            ],
            if (_personasAdelantos.containsKey(ent))
              _acordeonMovimientos(context, ent),
          ],
        ),
      );
    return Padding(
      padding: const EdgeInsets.only(bottom: AppEspacio.lg),
      child: atenuada
          ? Opacity(opacity: 0.72, child: tarjeta)
          : tarjeta,
    );
  }

  /// Nombre legible del destino del bono.
  /// P-GES-32 (GES-204 A-11): el nombre sale de la foto de
  /// personas del mes — antes solo se reconocían dos claves
  /// escritas a mano y cualquier otra caía en «Ambos»,
  /// mintiendo el destino.
  String _nombreDestino(String d) {
    if (d == 'ambos') return 'Ambos';
    return _personasAdelantos[d]?.nombre ?? d;
  }

  /// Fila de bono con nota y botón eliminar.
  /// 1.41 (G41): el resumen de bonos vive en el
  /// subtítulo del acordeón «Movimientos y ajustes» de
  /// cada entrenador; el resumen global desapareció con
  /// la tarjeta «Bonos del mes».
  Widget _buildFilaBono(
      BuildContext context, Map<String, dynamic> b) {
    final monto = (b['monto'] as num?)?.toDouble() ?? 0;
    final nota = '${b['nota'] ?? ''}';
    final destino = _nombreDestino('${b['entrenador'] ?? 'ambos'}');
    // 1.28 (M3-A4): un bono rechazado por el servidor se sigue
    // MOSTRANDO (no se pierde en silencio) con su aviso, y no
    // suma en ningún total (NominaCalc lo salta).
    final rechazado = b['rechazado'] == true;
    // 1.36 H-B3 (136-801): con el mes de su destino ya
    // liquidado, el bono no se puede eliminar — el botón
    // nace deshabilitado y el motivo va en el tooltip (no
    // se descubre al tocar).
    final claveDestino = '${b['entrenador'] ?? 'ambos'}';
    // P-GES-32: los objetivos de «ambos» son las personas
    // de la foto, no dos claves escritas a mano.
    final objetivosDestino = claveDestino == 'ambos'
        ? _personasAdelantos.keys.toList()
        : [claveDestino];
    final destinoLiquidado =
        objetivosDestino.any((c) => _nominaLiquidadaMes[c] == true);
    // P-GES-32 (GES-204 A-14): sin id válido no hay botón
    // de eliminar — pulsar enviaría la cadena «null»
    // contra el servicio.
    final idBono = b['id'];
    final idBonoValido = idBono != null &&
        '$idBono'.trim().isNotEmpty &&
        '$idBono' != 'null';
    return Padding(padding: const EdgeInsets.only(bottom: AppEspacio.sm), child: Tarjeta(padding: EdgeInsets.zero, child: ListTile(
        leading: Icon(
          monto >= 0 ? Icons.add_circle_rounded : Icons.remove_circle_rounded,
          color: colorCifraNomina(monto),
        ),
        title: Text(
          '${monto > 0 ? '+' : ''}${fmtMonto(monto)} CUP — $destino',
          style: const TextStyle(fontWeight: FontWeight.w600),
        ),
        subtitle: (nota.isEmpty && !rechazado)
            ? null
            : Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (nota.isNotEmpty) Text(nota),
                  if (rechazado)
                    Text(
                      'Rechazado por el servidor: no cuenta en la nómina.',
                      style: AppTexto.metadato
                          .copyWith(color: AppColores.error),
                    ),
                ],
              ),
        trailing: idBonoValido
            ? IconButton(
                icon: const Icon(Icons.delete_outline_rounded,
                    color: AppColores.error),
                tooltip: destinoLiquidado
                    ? 'Mes liquidado: no se puede eliminar'
                    : _soloLectura
                        ? 'Mes pasado: solo lectura'
                        : 'Eliminar bono',
                onPressed: destinoLiquidado || _soloLectura
                    ? null
                    : () => _eliminarBono('${b['id']}'),
              )
            : null,
      )));
  }


  @override
  Widget build(BuildContext context) {
    // 1.39 (Argón M5-07): el candado de can_view_payroll
    // vive TAMBIÉN aquí, como en MiNominaScreen — la
    // pantalla es alcanzable por un entrenador desde el
    // Home («Mi base del mes») y enseñaba la nómina
    // completa de ambos sin tener el permiso.
    if (!AuthService().isOwner &&
        !PermisosEntrenador().canViewPayroll) {
      return Scaffold(
        appBar: widget.embebida
            ? null
            : appBarIron( 'Nómina del mes'),
        body: const Center(
            child: Text('No tienes permiso para ver la nómina.')),
      );
    }
    // v1.3.9: el entrenador también puede ver su nómina.
    // El dueño ve el desglose completo + bonos por entrenador.
    // 1.41 (G41): la tarifa ya NO se edita aquí — vive en
    // App y Reglas › Ajustes, sobre la misma clave
    // compartida; aquí solo se LEE (en la banda).
    final pagoPorCliente = _tarifa;
    final base = _clientesPagados * pagoPorCliente;
    final ahora = ahoraHabana();
    final proyeccion =
        'Proyección al día ${ahora.day.toString().padLeft(2, '0')}/'
        '${ahora.month.toString().padLeft(2, '0')}';
    final esDueno = AuthService().isOwner;
    // A3 (adjudicación): la banda del NETO TOTAL es
    // permanente para el dueño; la condición vieja de
    // «suma a más de uno» venía del código, no de una
    // decisión. Para un entrenador con permiso de cifras
    // y una sola clave visible seguiría duplicando su
    // propia tarjeta, así que ahí no nace.
    final verBanda = esDueno ||
        (PermisosEntrenador().canVerCifras &&
            _clavesEntrenadoresNomina().length > 1);
    return Scaffold(
      appBar: widget.embebida
          ? null
          : appBarIron( 'Nómina del mes'),
      body: _cargando
          // 1.28 (M3-C6): esqueleto espejo de la pantalla.
          ? const SkeletonNomina()
          : _errorCarga != null
              ? EstadoError(
                  titulo: 'No se pudo cargar la nómina',
                  detalle: _errorCarga,
                  onReintentar: () {
                    setState(() {
                      _errorCarga = null;
                      _cargando = true;
                    });
                    _cargar();
                  },
                )
              : Column(
              children: [
                // F2B-18 (053-01): la cabecera del mes vive
                // FUERA del scroll (fija arriba), no desaparece
                // al desplazar ni en carga/error.
                Padding(
                  padding: const EdgeInsets.fromLTRB(AppEspacio.lg,
                      AppEspacio.lg, AppEspacio.lg, 0),
                  child: _cabeceraMes(context),
                ),
                Expanded(
                  child: RefrescoIron(
              onRefresh: _actualizarNomina,
              child: ListView(
              padding: const EdgeInsets.all(AppEspacio.lg),
              children: [
                if (verBanda) ...[
                  _bandaNomina(context, base, proyeccion),
                  const SizedBox(height: 16),
                ],
                // F3B-15 (1.48): bajo el mes fijo, la
                // tarjeta de progreso del dueño (liquidadas
                // x de n + pendiente héroe).
                if (esDueno) ...[
                  _tarjetaProgresoNomina(context, base),
                  const SizedBox(height: 16),
                ],
                // 1.41 (G41, FR-16): las solicitudes de
                // adelanto por revisar entran a la propia
                // Nómina, como banner condicional.
                if (esDueno && _solicitudesPendientes > 0) ...[
                  _bannerSolicitudes(context),
                  const SizedBox(height: 16),
                ],
                // 1.50 (A9e-18): con la lectura fallida se
                // dice eso, no «ninguna pendiente» en
                // silencio (el banner no nace y el motivo
                // queda visible).
                if (esDueno && _solicitudesFallo) ...[
                  const Text(
                      'No se pudieron leer las solicitudes de '
                      'adelanto: puede haber pendientes por '
                      'revisar.',
                      style: AppTexto.secundario),
                  const SizedBox(height: 16),
                ],
                // F3B-15: la lista se trabaja como una
                // lista que se va cerrando — pendientes
                // primero, y se DECLARA en un microtexto
                // cuando el orden mezcla los dos grupos.
                if (esDueno &&
                    _clavesEntrenadoresNomina().length > 1 &&
                    _hayMezclaPendientesNomina(base)) ...[
                  Text(
                    'Pendientes de liquidar primero; las '
                    'liquidadas y las de importe cero van '
                    'al final, atenuadas.',
                    style: AppTexto.metadato,
                  ),
                  const SizedBox(height: AppEspacio.sm),
                ],
                for (final ent in ordenarNominaPendientesPrimero(
                  _clavesEntrenadoresNomina(),
                  liquidada: (c) =>
                      _nominaLiquidadaMes[c] ?? false,
                  total: (c) => _desgloseEntrenador(c, base).total,
                ))
                  _tarjetaEntrenadorNomina(context, ent, base),
                // 1.41 (G41, FR-07): la puerta del cierre,
                // compacta y al FINAL del scroll (solo
                // dueño, como siempre).
                if (esDueno) _puertaCierre(context),
              ],
              ),
                  ),
                ),
              ],
            ),
    );
  }

  
  // ----------------------------------------------------------------
  // v1.8.0: Adelantos — sección por entrenador (lista del mes,
  // registrar/anular solo dueño, marcar nómina como pagada).
  // ----------------------------------------------------------------

  /// T22 (1.20): línea de acuse de la nómina liquidada: si
  /// el entrenador ya confirmó (espejo), su fecha; si no,
  /// que sigue pendiente de su confirmación.
  Widget _lineaAcuseNomina(
      BuildContext context, String ent, String nombre) {
    final conf = _confirmacionMes[ent];
    final fechaConf = '${conf?['confirmada_en'] ?? ''}';
    if (conf != null && fechaConf.length >= 10) {
      return Padding(
        padding: const EdgeInsets.only(top: AppEspacio.xs),
        child: Text(
          '✓ $nombre confirmó que recibió su nómina el '
          '${fmtFecha(fechaConf.substring(0, 10))}.',
          style:
              AppTexto.cuerpo.copyWith(color: AppColores.exito),
        ),
      );
    }
    return Padding(
      padding: const EdgeInsets.only(top: AppEspacio.xs),
      child: Text(
        'Nómina liquidada · $nombre aún no confirma la '
        'recepción.',
        style: AppTexto.secundario,
      ),
    );
  }

  /// 1.41 (G41, FR-13): el acordeón único «Movimientos y
  /// ajustes» de la tarjeta del entrenador: funde los
  /// adelantos y los bonos DE ESE entrenador (la tarjeta
  /// global «Bonos del mes» desaparece). En mes pasado
  /// (solo lectura) no ofrece registrar ni agregar.
  Widget _acordeonMovimientos(BuildContext context, String ent) {
    final persona = _personasAdelantos[ent]!;
    final libro = _libroMes[ent];
    // 1.39 (Argón M5-12): el mes cargado, no el del reloj.
    final pref = _prefVigente;
    final items = (libro?.items ?? const [])
        .where((e) => '${e['mes_nomina']}' == pref)
        .toList();
    final todos = _eventosAdelantos[ent] ?? const [];
    final anulados = <int>{
      for (final e in todos)
        if (e['reverso_de'] != null)
          (e['reverso_de'] as num).toInt(),
    };
    final esDueno = AuthService().isOwner;
    final liquidada = _nominaLiquidadaMes[ent] ?? false;
    final adelantosMes = libro?.adelantos ?? 0;
    final bonosEnt = [
      for (final b in _bonos)
        if ('${b['entrenador'] ?? 'ambos'}' == ent ||
            '${b['entrenador'] ?? 'ambos'}' == 'ambos')
          b,
    ];
    // El resumen de bonos cuenta solo los que CUENTAN
    // (un rechazado se muestra en la lista con su aviso,
    // pero no entra ni en el conteo ni en la suma: la
    // regla de R3-N1 que fijaba el resumen global, ahora
    // por entrenador).
    final bonosQueCuentan = [
      for (final b in bonosEnt)
        if (b['rechazado'] != true) b,
    ];
    var sumaBonos = 0.0;
    for (final b in bonosQueCuentan) {
      sumaBonos += (b['monto'] as num?)?.toDouble() ?? 0;
    }
    final partesResumen = <String>[
      if (items.isNotEmpty)
        '${items.length} '
            '${items.length == 1 ? 'movimiento' : 'movimientos'} · '
            '${adelantosMes == 0 ? '' : (adelantosMes > 0 ? '−' : '+')}'
            '${fmtMonto(adelantosMes.abs())} CUP',
      if (bonosQueCuentan.isNotEmpty)
        '${bonosQueCuentan.length} '
            '${bonosQueCuentan.length == 1 ? 'bono' : 'bonos'} · '
            '${sumaBonos == 0 ? '' : (sumaBonos > 0 ? '+' : '−')}'
            '${fmtMonto(sumaBonos.abs())} CUP',
    ];
    return Padding(
      padding: const EdgeInsets.only(top: AppEspacio.lg),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Divider(),
          ExpansionTile(
            tilePadding: EdgeInsets.zero,
            childrenPadding: EdgeInsets.zero,
            leading: Icon(Icons.payments_rounded,
                size: 18, color: AppColores.textoSecundario(context)),
            title: const Text('Movimientos y ajustes',
                style: AppTexto.subtitulo),
            subtitle: Text(
              partesResumen.isEmpty
                  ? 'Sin movimientos este mes'
                  : partesResumen.join(' · '),
              style: AppTexto.secundario,
            ),
            children: [
              // T22 (1.20): acuse del entrenador (solo
              // lectura para el dueño; el entrenador
              // confirma en su pantalla «Mi nómina»).
              if (liquidada)
                _lineaAcuseNomina(context, ent, persona.nombre),
              Align(
                alignment: Alignment.centerLeft,
                child: Text('Adelantos',
                    style: AppTexto.metadato
                        .copyWith(fontWeight: FontWeight.w700)),
              ),
              if (esDueno && !liquidada && !_soloLectura)
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton.icon(
                    icon: const Icon(Icons.add_rounded, size: 18),
                    label: const Text('Registrar'),
                    onPressed: () =>
                        _dialogoRegistrarAdelanto(context, ent),
                  ),
                ),
              if (items.isEmpty)
                const Align(
                  alignment: Alignment.centerLeft,
                  child: Text('Sin adelantos este mes.',
                      style: AppTexto.cuerpo),
                )
              else
                for (final e in items)
                  _filaAdelanto(context, e, anulados, esDueno,
                      liquidada: liquidada,
                      entrenadorId: persona.id,
                      mesNomina: pref),
              const SizedBox(height: AppEspacio.sm),
              Align(
                alignment: Alignment.centerLeft,
                child: Text('Bonos',
                    style: AppTexto.metadato
                        .copyWith(fontWeight: FontWeight.w700)),
              ),
              if (liquidada)
                const Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                      'Su nómina está liquidada: sus bonos no '
                      'se pueden cambiar.',
                      style: AppTexto.secundario),
                ),
              if (bonosEnt.isEmpty)
                const Align(
                  alignment: Alignment.centerLeft,
                  child: Text('Sin bonos este mes.',
                      style: AppTexto.cuerpo),
                )
              else
                for (final b in bonosEnt) _buildFilaBono(context, b),
              // N141-01-05 (Neon, MEDIO confirmado):
              // espejo de «Registrar» — con el entrenador
              // ya liquidado el botón no se ofrece: la
              // guarda N-6 del guardado rechazaba el bono
              // tras el rodeo de la hoja («ya está
              // liquidado»), una pared al final del camino.
              if (esDueno && !_soloLectura && !liquidada)
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton.icon(
                    icon: const Icon(Icons.add_rounded, size: 18),
                    label: const Text('Agregar bono'),
                    // La hoja nace con ESTE entrenador
                    // preseleccionado (G41); el guardado
                    // conserva la guarda N-6: un destino
                    // liquidado no admite bonos.
                    onPressed: () => _abrirHojaAgregarBono(context,
                        entrenadorInicial: ent),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }


  /// 1.41 (G41, FR-03): liquidar la nómina de [ent], a
  /// primer nivel desde su tarjeta. El FLUJO es el de
  /// siempre, sin tocar una coma de la fórmula ni de la
  /// foto: resumen de pantalla → confirmación por
  /// DESLIZADOR solo con el neto (FR-04) → recálculo
  /// FRESCO (foto + precalc + bonos) → diálogo «La cifra
  /// cambió» SOLO si difiere → liquidarNomina → resumen
  /// para WhatsApp.
  Future<void> _liquidarNomina(BuildContext context, String ent) async {
    // N-7 (1.22): guarda anti-doble toque en la
    // liquidación (un doble toque encolaba dos
    // liquidaciones del mismo mes).
    if (_operando) return;
    _operando = true;
    // P-GES-31 (GES-204 A-05/A-06): TODO el flujo vive
    // dentro del try — la persona se resuelve dentro (con
    // `!` fuera, una clave ausente lanzaba ANTES del try y
    // _operando quedaba pegado toda la sesión) y cualquier
    // fallo posterior al deslizador (recalcular, encolar,
    // comprobar el estado) cae en el catch con aviso, no en
    // un error mudo sin recarga.
    var nombreLiq = ent;
    // 1.50 (A9e-16): marca de fase para el catch — si la
    // liquidación ya se encoló, un fallo posterior NO es
    // «no se pudo liquidar».
    var liquidacionEncolada = false;
    try {
      final persona = _personasAdelantos[ent];
      if (persona == null) {
        if (mounted) {
          mostrarSnack(context,
              'Este entrenador ya no está en la foto del mes: '
              'recarga la pantalla antes de liquidar.',
              significado: SignificadoChip.error);
        }
        return;
      }
      nombreLiq = persona.nombre;
      // 1.39 (Argón M5-12): el mes cargado, no el del reloj.
      final pref = _prefVigente;
      // P-GES-31 (GES-204 A-02/B-09): PRE-CHEQUEO del
      // estado real de la liquidación ANTES de pedir la
      // confirmación: si ya está liquidada (o marcada en
      // este teléfono), no se liquida dos veces; y si el
      // estado NO se puede comprobar, tampoco se liquida
      // (fail-closed: «no comprobado» no vale como «no
      // liquidada»).
      final EstadoLiquidacionNomina estadoPrevio;
      try {
        estadoPrevio = await AdelantosService.instance
            .estadoLiquidacionNomina(pref, persona.id);
      } catch (e) {
        AppLog.error('nomina', 'liquidar_prechequeo_fallo',
            d: '$e');
        if (mounted) {
          mostrarSnack(context,
              'No se pudo comprobar si la nómina de '
              '${persona.nombre} ya está liquidada: no se '
              'liquida hasta comprobarlo.',
              significado: SignificadoChip.error);
        }
        return;
      }
      if (estadoPrevio != EstadoLiquidacionNomina.noLiquidada) {
        if (mounted) {
          mostrarSnack(context,
              estadoPrevio ==
                      EstadoLiquidacionNomina.pendienteSync
                  ? 'La nómina de ${persona.nombre} ya está '
                      'marcada como pagada en este teléfono '
                      '(se sincronizará): no se liquida dos '
                      'veces.'
                  : 'La nómina de ${persona.nombre} ya está '
                      'liquidada: no se liquida dos veces.',
              significado: SignificadoChip.alerta);
          _cargar();
        }
        return;
      }
      // T22 (1.20): el resumen se calcula ANTES
      // del diálogo: lo que el dueño ve al
      // confirmar es exactamente la foto que
      // viaja con la liquidación.
      final libroLiq = _libroMes[ent];
      final baseLiq = _clientesPagados * _tarifa;
      // 1.49 (A9e-07): el ensamblado sale de
      // NominaCalc.filaViva (los nombres locales se
      // conservan: aguas abajo se comparan contra el
      // recálculo fresco y viajan en el resumen).
      final filaLiq = NominaCalc.filaViva(
        base: baseLiq,
        bonos: _bonos,
        ent: ent,
        comision: _comisionDosis[ent]?.total ?? 0,
        adelantos: libroLiq?.adelantos,
        deudaEntrante: libroLiq?.deudaEntrante,
      );
      final bonoLiq = filaLiq.bono;
      final comisionLiq = filaLiq.comision;
      final adelantosLiq = filaLiq.adelantos;
      final deudaLiq = filaLiq.deudaEntrante;
      final netoLiq = filaLiq.total;
      // 1.29 (Oleada 2, FB-14): aviso honesto
      // ANTES de confirmar el pago — si en
      // ESTE teléfono quedan ventas de
      // servicio de esta persona aún en cola,
      // su comisión no está en el neto de la
      // foto (la foto del dueño es del
      // espejo): liquidar sin decirlo pagaba
      // de menos en silencio. El conteo es el
      // de la foto espejo+cola (atribuidas a
      // ella, sin las ya espejadas).
      // P-GES-31 (GES-204 A-07/B-04): el conteo sale del
      // ayudante compartido con la tarjeta — y si la
      // lectura FALLA, liquidar se BLOQUEA: el catch vacío
      // de antes convertía el fallo en «cero pendientes»
      // justo antes de pagar de menos en silencio.
      final conteoSinSubir = await _contarVentasSinSubir(persona);
      if (conteoSinSubir == null) {
        if (mounted) {
          mostrarSnack(context,
              'No se pudo comprobar si quedan ventas sin '
              'subir de ${persona.nombre}: no se liquida '
              'hasta comprobarlo.',
              significado: SignificadoChip.error);
        }
        return;
      }
      final ventasSinSubir = conteoSinSubir;
      if (!context.mounted) return;
      // F2B-18 (053-21): el aviso de ventas sin subir va
      // ANTES del neto, no enterrado tras él.
      final mensajeLiq = StringBuffer()
        ..write(ventasSinSubir > 0
            ? 'Ojo: en ESTE teléfono quedan $ventasSinSubir '
                'venta${ventasSinSubir == 1 ? '' : 's'} '
                'de ${persona.nombre} sin subir. Su '
                'comisión entrará cuando se sincronicen; '
                'este neto aún no la trae.\n\n'
            : '')
        ..write('Neto a pagar: '
            '${fmtMonto(netoLiq)} CUP.')
        ..write('\n\nEl mes quedará marcado como '
            'pagado y no se reescribe: los '
            'adelantos que se registren con fecha '
            'de este mes caerán en la nómina del '
            'mes siguiente. ${persona.nombre} verá '
            'el resumen y podrá confirmar que la '
            'recibió.');
      // P-GES-31 (GES-204 A-04): liquidar a mitad de mes
      // paga una PROYECCIÓN, y la confirmación lo dice
      // antes de deslizar (el éxito ya no anuncia un
      // cierre que no es).
      if (_esMesActual) {
        mensajeLiq.write('\n\nEstás liquidando antes del '
            'último día del mes: estas cifras son la '
            'proyección de hoy, no el cierre del mes.');
      }
      // 1.41 (G41, FR-04): la confirmación de la
      // liquidación es el DESLIZADOR de la casa
      // (la primitiva de dinero crítico) y su
      // mensaje lleva SOLO el neto a pagar: el
      // desglose vive en la tarjeta, y si el
      // recálculo fresco difiere, el diálogo
      // «La cifra cambió» de abajo lo enseña
      // completo antes de liquidar.
      final ok = await confirmarDeslizando(
        context,
        titulo:
            'Liquidar nómina de ${persona.nombre}',
        mensaje: mensajeLiq.toString(),
        textoDeslizar: 'Desliza para liquidar',
        textoConfirmando: 'Liquidando…',
        icono: Icons.fact_check_rounded,
      );
      if (!ok) return;
      // 1.28 (M3-A4): lo que se LIQUIDA se
      // recalcula FRESCO tras el «Sí, pagada». El
      // diálogo mostró la foto de pantalla (es lo
      // que el dueño leyó), pero entre la carga
      // de la pantalla y la confirmación pudo
      // entrar un sync, un adelanto o un bono: la
      // liquidación congelaba entonces una foto
      // VIEJA como si fuera la del momento de
      // pagar. Se rearma desde la foto compartida
      // (con su guardia de huella) + el conteo
      // asegurado del precálculo + los bonos por
      // el camino con migración. Si la persona ya
      // no está en la foto fresca, no se liquida
      // nada y se avisa: jamás liquidar a ciegas.
      // 1.39 (Argón M5-02): si la foto fresca no
      // se puede armar (fallo de lectura
      // señalado por fotoNominaMes), no se
      // liquida a ciegas: el mismo aviso que
      // cuando la persona ya no está en la foto.
      final FotoNominaMes fotoF;
      try {
        fotoF = await fotoNominaMes(pref);
      } catch (e) {
        AppLog.error('nomina',
            'liquidar_foto_fallo',
            d: '$e');
        if (mounted) {
          mostrarSnack(context,
              'No se pudo recalcular la nómina '
              'de ${persona.nombre}: inténtalo de nuevo',
              significado: SignificadoChip.error);
        }
        return;
      }
      final personaF = fotoF.personas[ent];
      final libroF = fotoF.libroMes[ent];
      if (personaF == null) {
        if (mounted) {
          mostrarSnack(context,
              'No se pudo recalcular la nómina '
              'de ${persona.nombre}: inténtalo de nuevo',
              significado: SignificadoChip.error);
        }
        return;
      }
      // 1.50 (A9e-14): el conteo fresco para LIQUIDAR va
      // por asegurarSeguro, como la carga de pantalla: la
      // vía asegurar() puentea un fallo de lectura a 0 y
      // la liquidación congelaba una base falsa de 0 al
      // pagar. Si el conteo no es fiable (null), NO se
      // liquida: el mismo aviso que con la foto fallida.
      final pagaronF =
          await NominaPrecalc.instance.asegurarSeguro(pref);
      if (pagaronF == null) {
        if (mounted) {
          mostrarSnack(context,
              'No se pudo recalcular la nómina '
              'de ${persona.nombre}: inténtalo de nuevo',
              significado: SignificadoChip.error);
        }
        return;
      }
      final bonosF =
          await leerBonosMesConMigracion(pref);
      // 1.49 (A9e-07): el ensamblado fresco sale de
      // NominaCalc.filaViva sobre los bonos recién
      // leídos (bonosF), con los mismos operandos.
      final filaF = NominaCalc.filaViva(
        base: pagaronF * fotoF.tarifa.toDouble(),
        bonos: bonosF,
        ent: ent,
        comision: fotoF.comisionDosis[ent]?.total ?? 0,
        adelantos: libroF?.adelantos,
        deudaEntrante: libroF?.deudaEntrante,
      );
      final bonoF = filaF.bono;
      final comisionF = filaF.comision;
      final baseF = filaF.base;
      final adelantosF = filaF.adelantos;
      final deudaF = filaF.deudaEntrante;
      final netoF = filaF.total;
      // 1.39 (G-A-25): si la foto fresca difiere
      // de la cifra que el dueño confirmó, el
      // consentimiento fue sobre OTRA cifra: se
      // re-muestra el diálogo con la fresca y se
      // exige una segunda confirmación antes de
      // liquidar. Si coincide, se liquida directo.
      if (fotoNominaDifiereDeConfirmada(
        baseConfirmada: baseLiq,
        bonoConfirmado: bonoLiq,
        comisionConfirmada: comisionLiq,
        adelantosConfirmados: adelantosLiq,
        deudaConfirmada: deudaLiq,
        netoConfirmado: netoLiq,
        pagaronConfirmados: _clientesPagados,
        baseFresca: baseF,
        bonoFresco: bonoF,
        comisionFresca: comisionF,
        adelantosFrescos: adelantosF,
        deudaFresca: deudaF,
        netoFresco: netoF,
        pagaronFrescos: pagaronF,
      )) {
        if (!context.mounted) return;
        final ok2 = await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: const Text('La cifra cambió'),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment:
                  CrossAxisAlignment.start,
              children: [
                Text(
                    'Al recalcular, la nómina de '
                    '${personaF.nombre} ya no es la '
                    'que confirmaste:',
                    style: AppTexto.subtitulo),
                const SizedBox(height: AppEspacio.sm),
                // 20×20 T3 · S08-26: antes → ahora en
                // CADA línea del desglose — antes solo se
                // enseñaba la cifra nueva y el neto
                // confirmado quedaba en la frase inicial.
                Text('Clientes que pagaron: '
                    '$_clientesPagados → $pagaronF × '
                    '${fmtMonto(fotoF.tarifa.toDouble())} CUP'),
                Text('Base: ${fmtMonto(baseLiq)} → '
                    '${fmtMonto(baseF)} CUP'),
                // F2B-18 (054-01 ALTA): el desglose pinta
                // TAMBIÉN los negativos — un bono negativo
                // entra en la liquidación y la suma visible
                // debe explicar el neto que se confirma.
                if (bonoLiq != 0 || bonoF != 0)
                  Text('Bono: ${fmtMonto(bonoLiq)} → '
                      '${fmtMonto(bonoF)} CUP'),
                if (comisionLiq != 0 || comisionF != 0)
                  Text('Comisión por dosis: '
                      '${fmtMonto(comisionLiq)} → '
                      '${fmtMonto(comisionF)} CUP'),
                if (adelantosLiq != 0 || adelantosF != 0)
                  Text('Adelantos: '
                      '−${fmtMonto(adelantosLiq)} → '
                      '−${fmtMonto(adelantosF)} CUP'),
                if (deudaLiq != 0 || deudaF != 0)
                  Text('Deuda del mes anterior: '
                      '−${fmtMonto(deudaLiq)} → '
                      '−${fmtMonto(deudaF)} CUP'),
                const Divider(),
                Text('Neto a pagar: '
                    '${fmtMonto(netoLiq)} → '
                    '${fmtMonto(netoF)} CUP',
                    style: AppTexto.subtitulo),
                const SizedBox(height: AppEspacio.sm),
                const Text(
                    '¿Liquidar con esta cifra nueva?'),
              ],
            ),
            actions: [
              TextButton(
                onPressed: () =>
                    Navigator.of(ctx).pop(false),
                child: const Text('Cancelar'),
              ),
              FilledButton(
                onPressed: () =>
                    Navigator.of(ctx).pop(true),
                child: const Text('Sí, liquidar'),
              ),
            ],
          ),
        );
        if (ok2 != true) return;
      }
      // 1.50 (A9e-15): RE-CHEQUEO fail-closed justo antes
      // de encolar, como el del inicio — entre el
      // prechequeo, el deslizador y el posible diálogo
      // «La cifra cambió» pudo entrar por sync la
      // liquidación de esta misma nómina: sin esta segunda
      // mirada, la escritura la pisaba con una segunda
      // liquidación. La foto fresca y el estado vivo deben
      // decir AMBOS «no liquidada».
      // M08-03: la foto fresca trae el estado; cualquier
      // estado distinto de noLiquidada bloquea la segunda
      // liquidación (el estado vivo de abajo manda igual).
      if (fotoF.liquidadas[ent] !=
          EstadoLiquidacionNomina.noLiquidada) {
        if (mounted) {
          mostrarSnack(context,
              'La nómina de ${persona.nombre} ya está '
              'liquidada: no se liquida dos veces.',
              significado: SignificadoChip.alerta);
          _cargar();
        }
        return;
      }
      final EstadoLiquidacionNomina estadoJustoAntes;
      try {
        estadoJustoAntes = await AdelantosService.instance
            .estadoLiquidacionNomina(pref, personaF.id);
      } catch (e) {
        AppLog.error('nomina', 'liquidar_rechequeo_fallo',
            d: '$e');
        if (mounted) {
          mostrarSnack(context,
              'No se pudo comprobar si la nómina de '
              '${persona.nombre} ya está liquidada: no se '
              'liquida hasta comprobarlo.',
              significado: SignificadoChip.error);
        }
        return;
      }
      if (estadoJustoAntes != EstadoLiquidacionNomina.noLiquidada) {
        if (mounted) {
          mostrarSnack(context,
              estadoJustoAntes ==
                      EstadoLiquidacionNomina.pendienteSync
                  ? 'La nómina de ${persona.nombre} ya está '
                      'marcada como pagada en este teléfono '
                      '(se sincronizará): no se liquida dos '
                      'veces.'
                  : 'La nómina de ${persona.nombre} ya está '
                      'liquidada: no se liquida dos veces.',
              significado: SignificadoChip.alerta);
          _cargar();
        }
        return;
      }
      // 1.50 A9b-14: la foto con las comisiones SIN
      // calcular no es válida para pagar: se bloquea la
      // liquidación hasta recalcular (la base se puede
      // preparar, pagar no).
      if (!fotoF.comisionesCalculadas) {
        if (mounted) {
          mostrarSnack(context,
              'Comisiones no calculadas: la foto de este '
              'mes no trae las comisiones de servicios. '
              'Recarga la nómina antes de pagar.',
              significado: SignificadoChip.error);
        }
        return;
      }
      await AdelantosService.instance.liquidarNomina(
        mes: pref,
        entrenadorId: personaF.id,
        entrenadorNombre: personaF.nombre,
        entrenadorTelegramId: personaF.telegramId,
        tarifaPorCliente: fotoF.tarifa.toDouble(),
        neto: netoF,
        base: baseF,
        bonos: bonoF,
        comisiones: comisionF,
        adelantos: adelantosF,
        deudaEntrante: deudaF,
      );
      // 1.50 (A9e-16): desde aquí la liquidación YA está
      // encolada — la fase posterior (leer el estado,
      // armar el resumen, mostrarlo) queda SEPARADA de la
      // escritura: si falla, el catch exterior ya no dice
      // «No se pudo liquidar» sobre una liquidación hecha
      // (ese anuncio falso empujaba a pagar dos veces).
      liquidacionEncolada = true;
      // 1.39 (G-A-26): liquidarNomina solo
      // ENCOLA la op (el push va en segundo
      // plano, sin await): el respaldo real de
      // la liquidación en este instante es «en
      // cola», y el diálogo de abajo se rotula
      // con ese estado, no como hecho del
      // servidor.
      // 1.50 (A9e-16): la lectura del estado va en su
      // propio try: si falla, el diálogo se rotula como
      // pendiente de sincronizar (lo único seguro: la op
      // está en cola y no consta aplicada).
      var liqPendienteSync = true;
      try {
        final estadoLiq = await AdelantosService
            .instance
            .estadoLiquidacionNomina(pref, personaF.id);
        liqPendienteSync = estadoLiq ==
            EstadoLiquidacionNomina.pendienteSync;
      } catch (e) {
        AppLog.error('nomina', 'liquidar_estado_post_fallo',
            d: '$e');
      }
      if (mounted) {
        // 1.28 (M3-B1): el resumen LISTO PARA
        // ENVIAR, armado con las cifras FRESCAS
        // que se acaban de liquidar (las mismas
        // que entraron en liquidarNomina): el
        // dueño lo comparte al entrenador sin
        // reescribir ni una cifra. La deuda
        // saliente se deriva de esas mismas
        // cifras (el exceso de adelantos + deuda
        // sobre el bruto, la semántica del libro).
        final brutoF = baseF + bonoF + comisionF;
        final deudaSalienteF =
            (adelantosF + deudaF) > brutoF
                ? (adelantosF + deudaF) - brutoF
                : 0.0;
        final textoResumen = textoResumenNominaWhatsApp(
          nombre: personaF.nombre,
          mesEtiqueta:
              '${_nombreMes(int.parse(pref.substring(5, 7)))} '
              'de ${pref.substring(0, 4)}',
          clientesPagados: pagaronF,
          tarifa: fotoF.tarifa.toDouble(),
          base: baseF,
          bono: bonoF,
          comision: comisionF,
          adelantos: adelantosF,
          deudaEntrante: deudaF,
          deudaSaliente: deudaSalienteF,
          neto: netoF,
        );
        await showDialog<void>(
          context: context,
          builder: (ctx) => AlertDialog(
            // 1.39 (G-A-26): con la op aún en
            // cola, el título dice el estado
            // local real; «Nómina pagada ✓»
            // solo si ya consta aplicada o
            // espejada al abrir el diálogo.
            title: Text(liqPendienteSync
                ? 'Marcada como pagada · se sincronizará'
                : 'Nómina pagada ✓'),
            content: SingleChildScrollView(
              child: Column(
                crossAxisAlignment:
                    CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (liqPendienteSync) ...[
                    const Text(
                        'La liquidación quedó marcada '
                        'en este teléfono: se '
                        'sincronizará en cuanto haya '
                        'conexión y aún no consta '
                        'aplicada en el servidor.'),
                    const SizedBox(
                        height: AppEspacio.sm),
                  ],
                  SelectableText(textoResumen),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () =>
                    Navigator.of(ctx).pop(),
                child: const Text('Cerrar'),
              ),
              FilledButton.icon(
                icon: const Icon(Icons.share_rounded,
                    size: 18),
                label: const Text('Compartir resumen'),
                onPressed: () =>
                    Share.share(textoResumen),
              ),
            ],
          ),
        );
        if (mounted) _cargar();
      }
    } catch (e) {
      // P-GES-31 (GES-204 A-05): ningún paso de la
      // liquidación queda sin aviso — asegurar el conteo,
      // leer los bonos, encolar la liquidación o comprobar
      // su estado lanzaban tras el deslizador sin snack ni
      // recarga y el dueño no sabía si pagó o no.
      // 1.50 (A9e-16): si la op YA se encoló, el aviso dice
      // la verdad de la fase — quedó liquidada y lo que
      // falló fue el resumen posterior; jamás «no se pudo
      // liquidar» sobre una liquidación hecha.
      if (liquidacionEncolada) {
        AppLog.error('nomina', 'liquidar_post_fallo', d: '$e');
        if (mounted) {
          mostrarSnack(context,
              'La nómina de $nombreLiq quedó liquidada '
              '(se sincronizará), pero no se pudo mostrar '
              'el resumen: ${mensajeErrorAmable(e)}',
              significado: SignificadoChip.alerta);
          _cargar();
        }
      } else {
        AppLog.error('nomina', 'liquidar_fallo', d: '$e');
        if (mounted) {
          mostrarSnack(context,
              'No se pudo liquidar la nómina de $nombreLiq: '
              '${mensajeErrorAmable(e)}',
              significado: SignificadoChip.error);
        }
      }
    } finally {
      _operando = false;
    }
  }

  Widget _filaAdelanto(BuildContext context, Map<String, dynamic> e,
      Set<int> anulados, bool esDueno,
      {bool liquidada = false,
      String? entrenadorId,
      String? mesNomina}) {
    final id = (e['id'] as num?)?.toInt();
    final esReverso = e['reverso_de'] != null;
    final estaAnulado = id != null && anulados.contains(id);
    final pendiente = e['pendiente'] == 1;
    final anulacionPendiente = e['anulacion_pendiente'] == 1;
    final correccionPendiente =
        e['origen_corregido_pendiente'] == 1;
    final monto = (e['monto'] as num?)?.toDouble() ?? 0;
    final origen = '${e['origen'] ?? ''}' == 'fondo_dueno'
        // P-GES-32 (GES-204 A-11): sin nombre propio fijo
        // en el código — es el bolsillo del dueño.
        ? 'del bolsillo del dueño'
        : 'de la caja del turno';
    final metodo = '${e['metodo'] ?? 'efectivo'}';
    final nota = '${e['nota'] ?? ''}';
    // 20×20 T2 · S08-30: las dos acciones ocasionales de
    // la fila, con sus guardas de siempre, calculadas una
    // vez — abajo viven plegadas en un solo menú ⋮.
    // P-GES-32 (GES-204 A-09): en un mes pasado cerrado
    // (solo lectura) no se ofrece anular/corregir para que
    // el servicio lo rechace al final del recorrido.
    final puedeAnular = esDueno &&
        !liquidada &&
        !_soloLectura &&
        !esReverso &&
        !estaAnulado &&
        !anulacionPendiente &&
        id != null;
    // W3 (1.20): corregir el origen exige además que no
    // haya corrección en curso y que haya a dónde moverlo
    // (sin sentido si ya es fondo_dueno por transferencia).
    final puedeCorregir = puedeAnular &&
        !correccionPendiente &&
        ('${e['origen'] ?? 'caja_turno'}' == 'caja_turno' ||
            metodo == 'efectivo');
    return Padding(
      padding: const EdgeInsets.only(bottom: AppEspacio.sm),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // 1.36 H-B3 (136-772): la fecha ya no va en una
          // caja fija de 86 dp — con texto grande a 360 dp
          // la fila desbordaba; la fecha cede con elipsis y
          // el importe también.
          Flexible(
            flex: 0,
            child: Text('${e['fecha'] ?? ''}',
                style: AppTexto.metadato,
                maxLines: 1,
                overflow: TextOverflow.ellipsis),
          ),
          const SizedBox(width: AppEspacio.sm),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  esReverso
                      ? 'Anulación de adelanto'
                      : 'Adelanto ($metodo, $origen)',
                  style: AppTexto.secundario.copyWith(
                    decoration: estaAnulado
                        ? TextDecoration.lineThrough
                        : null,
                  ),
                ),
                if (nota.isNotEmpty)
                  Text(nota,
                      style: AppTexto.metadato),
                if (estaAnulado)
                  Text('anulado',
                      style: AppTexto.metadato.copyWith(color: AppColores.error)),
                if (anulacionPendiente)
                  const Text('anulación en curso…',
                      style: AppTexto.metadato),
                if (correccionPendiente)
                  const Text('corrección de origen en curso…',
                      style: AppTexto.metadato),
                if (pendiente)
                  const Text('pendiente de sincronizar',
                      style: AppTexto.metadato),
              ],
            ),
          ),
          Flexible(
            flex: 0,
            child: Text(
              '${monto >= 0 ? '' : '+'}${fmtMonto(monto.abs())} CUP',
              style: AppTexto.secundario.copyWith(color: esReverso ? AppColores.exito : AppColores.error, fontWeight: FontWeight.w700),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.end,
            ),
          ),
          // S08-30: un solo hueco de acción al final de la
          // fila — el importe queda siempre en el mismo
          // sitio haya o no acciones.
          if (puedeAnular || puedeCorregir)
            PopupMenuButton<String>(
              icon: const Icon(Icons.more_vert_rounded, size: 20),
              tooltip: 'Acciones del adelanto',
              onSelected: (v) async {
                if (v == 'corregir') {
                  await _dialogoCorregirOrigen(context, e,
                      entrenadorId: entrenadorId,
                      mesNomina: mesNomina);
                  return;
                }
                // v == 'anular': el flujo de siempre.
                // (id viaja capturado: puedeAnular ya exigió
                // id != null, pero el compilador no promueve
                // a través de la bandera.)
                final idAnular = id;
                if (idAnular == null) return;
                // N-7 (1.22): guarda anti-doble toque.
                if (_operando) return;
                _operando = true;
                try {
                  final ok = await showDialog<bool>(
                    context: context,
                    builder: (ctx) => AlertDialog(
                      title: const Text('¿Anular este adelanto?'),
                      content: const Text(
                          'Se crea el apunte contrario (nunca se '
                          'borra). Si la caja de ese día ya se '
                          'liquidó, la anulación queda marcada como '
                          'fuera de cierre y no toca arqueos '
                          'cerrados.'),
                      actions: [
                        TextButton(
                          onPressed: () =>
                              Navigator.of(ctx).pop(false),
                          child: const Text('Cancelar'),
                        ),
                        FilledButton(
                          onPressed: () =>
                              Navigator.of(ctx).pop(true),
                          child: const Text('Anular'),
                        ),
                      ],
                    ),
                  );
                  if (ok != true) return;
                  try {
                    await AdelantosService.instance.anular(idAnular,
                        entrenadorId: entrenadorId,
                        mesNomina: mesNomina);
                  } catch (err) {
                    // M1: mes liquidado (u otro rechazo): se avisa
                    // y no se recarga como si hubiera funcionado.
                    if (mounted) {
                      AppLog.error('nomina', 'anular_adelanto_fallo', d: '$err');
                      mostrarSnack(context, mensajeErrorAmable(err), significado: SignificadoChip.error);
                    }
                    return;
                  }
                  if (mounted) _cargar();
                } finally {
                  _operando = false;
                }
              },
              itemBuilder: (ctx) => [
                if (puedeAnular)
                  const PopupMenuItem<String>(
                    value: 'anular',
                    child: Text('Anular adelanto'),
                  ),
                if (puedeCorregir)
                  const PopupMenuItem<String>(
                    value: 'corregir',
                    child: Text('Corregir origen'),
                  ),
              ],
            ),
        ],
      ),
    );
  }

  /// W3 (1.20): diálogo de corrección de origen de un adelanto.
  /// Explica el efecto en simple por dirección; la op la
  /// valida el servidor (guarda de mes liquidado incluida).
  ///
  /// Autoauditoría 1.22 #1 (2026-11-03): era la única acción
  /// de dinero de la pantalla sin la guarda _operando de N-7:
  /// un doble toque abría dos diálogos y podía encolar dos
  /// correcciones del mismo adelanto. La guarda vive en este
  /// envoltorio; el cuerpo no cambia.
  Future<void> _dialogoCorregirOrigen(
      BuildContext context, Map<String, dynamic> e,
      {String? entrenadorId, String? mesNomina}) async {
    if (_operando) return;
    _operando = true;
    try {
      await _dialogoCorregirOrigenReal(context, e,
          entrenadorId: entrenadorId, mesNomina: mesNomina);
    } finally {
      _operando = false;
    }
  }

  Future<void> _dialogoCorregirOrigenReal(
      BuildContext context, Map<String, dynamic> e,
      {String? entrenadorId, String? mesNomina}) async {
    final id = (e['id'] as num?)?.toInt();
    if (id == null) return;
    final origenActual = '${e['origen'] ?? 'caja_turno'}';
    final metodo = '${e['metodo'] ?? 'efectivo'}';
    var destino =
        origenActual == 'caja_turno' ? 'fondo_dueno' : 'caja_turno';
    // (M2-A A4) UNA sola foto de personas para todo el flujo:
    // _personasAdelantos puede recargarse con el diálogo
    // abierto y leer nombre/gaveta de dos fotos distintas
    // mezclaba el payload.
    final fotoPersonas = _personasAdelantos;
    // Gaveta inicial: la actual si se reconoce; si no, la del
    // propio adelanto.
    final gavetaActual = LocalDb.normalizarTelegramId(e['descuenta_a']);
    var gaveta = entrenadorId ?? 'duany';
    for (final entry in fotoPersonas.entries) {
      if (entry.value.telegramId != null &&
          entry.value.telegramId == gavetaActual) {
        gaveta = entry.key;
        break;
      }
    }
    // 1.36 H-C2 (136-797): la gaveta inicial ES la
    // opción que el selector va a mostrar — si la
    // reconocida no está entre las personas de la foto,
    // manda la primera (antes el selector pintaba una y
    // el guardado resolvía otra: fotoPersonas[gaveta]
    // podía ser null y descuentaA salía vacío).
    if (!fotoPersonas.containsKey(gaveta) &&
        fotoPersonas.isNotEmpty) {
      gaveta = fotoPersonas.keys.first;
    }
    // 20×20 T5 · S08-32: las gavetas ofrecidas son SOLO
    // personas con telegramId — sin identificador no hay
    // gaveta a la que cargar el pendiente, y elegirla
    // enviaba descuentaA: null en silencio.
    final entradasConTid = fotoPersonas.entries
        .where((e) => e.value.telegramId != null)
        .toList();
    if (destino == 'caja_turno' &&
        !entradasConTid.any((e) => e.key == gaveta) &&
        entradasConTid.isNotEmpty) {
      gaveta = entradasConTid.first.key;
    }
    final nombreEntrenador =
        fotoPersonas[entrenadorId]?.nombre ?? 'el entrenador';
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => AlertDialog(
          title: const Text('Corregir origen del adelanto'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                origenActual == 'caja_turno'
                    ? 'Hoy este adelanto cuenta como que salió de '
                        'la caja del turno (está en el «pendiente '
                        'a entregar» de un entrenador).'
                    : 'Hoy este adelanto cuenta como que salió de '
                        'tu bolsillo (no está en el «pendiente a '
                        'entregar» de nadie).',
                style: AppTexto.secundario,
              ),
              const SizedBox(height: 12),
              Text('¿De dónde salió en realidad?',
                  style: AppTexto.metadato.copyWith(fontWeight: FontWeight.w700)),
              Wrap(
                spacing: 8,
                children: [
                  ChoiceChip(
                    label: const Text('Mi bolsillo'),
                    selected: destino == 'fondo_dueno',
                    onSelected: (_) =>
                        setLocal(() => destino = 'fondo_dueno'),
                  ),
                  if (metodo == 'efectivo' &&
                      entradasConTid.isNotEmpty)
                    ChoiceChip(
                      label: const Text('Caja del turno'),
                      selected: destino == 'caja_turno',
                      onSelected: (_) =>
                          setLocal(() => destino = 'caja_turno'),
                    ),
                ],
              ),
              if (destino == 'caja_turno') ...[
                const SizedBox(height: 8),
                const Text('Sale de la gaveta de:',
                    style: AppTexto.metadato),
                SelectorIron<String>(
                  valor: fotoPersonas.containsKey(gaveta)
                      ? gaveta
                      : (fotoPersonas.keys.isNotEmpty
                          ? fotoPersonas.keys.first
                          : gaveta),
                  tituloPanel: 'Sale de la gaveta de',
                  opciones: [
                    for (final entry in entradasConTid)
                      OpcionSelector(entry.key, entry.value.nombre),
                  ],
                  alCambiar: (v) =>
                      setLocal(() => gaveta = v ?? gaveta),
                ),
                Text(
                  'Pasará a contar en el «pendiente a entregar» '
                  'de ese entrenador y seguirá descontando de la '
                  'nómina de $nombreEntrenador.',
                  style: AppTexto.metadato,
                ),
              ] else
                Text(
                  'Dejará de contar como pendiente a entregar de '
                  'cualquier entrenador. Seguirá descontando de '
                  'la nómina de $nombreEntrenador.',
                  style: AppTexto.metadato,
                ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('Cancelar'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(ctx).pop(true),
              child: const Text('Corregir'),
            ),
          ],
        ),
      ),
    );
    if (ok != true) return;
    // S08-32: con caja del turno, la gaveta elegida debe
    // tener identificador; si no, no se corrige a ciegas
    // con un descuentaA vacío.
    if (destino == 'caja_turno' &&
        fotoPersonas[gaveta]?.telegramId == null) {
      if (mounted) {
        mostrarSnack(context,
            'Esa gaveta no tiene identificador sincronizado: '
            'no se puede corregir el origen hacia ella.',
            significado: SignificadoChip.alerta);
      }
      return;
    }
    try {
      await AdelantosService.instance.corregirOrigen(id,
          nuevoOrigen: destino,
          descuentaA: destino == 'caja_turno'
              ? fotoPersonas[gaveta]?.telegramId
              : null,
          entrenadorId: entrenadorId,
          mesNomina: mesNomina);
    } catch (err) {
      if (mounted) {
        AppLog.error('nomina', 'mover_adelanto_fallo', d: '$err');
        mostrarSnack(context, mensajeErrorAmable(err),
            significado: SignificadoChip.error);
      }
      return;
    }
    if (mounted) {
      mostrarSnack(context,
          'Origen corregido (se sincronizará)',
          significado: SignificadoChip.exito);
      _cargar();
    }
  }

  Future<void> _dialogoRegistrarAdelanto(
      BuildContext context, String ent) async {
    // Ronda 17 M4-H1: registrar adelantos es solo del dueño.
    if (!AuthService().isOwner) return;
    // N-7 (1.22): guarda anti-doble toque.
    if (_operando) return;
    _operando = true;
    try {
      // (M2-A A4) UNA sola foto de personas: persona y
      // gavetaPersona salen de la MISMA lectura (antes la
      // gaveta se re-leía tras el diálogo y una recarga
      // intermedia mezclaba dos fotos en el payload).
      final fotoPersonas = _personasAdelantos;
      final persona = fotoPersonas[ent]!;
      // 1.27: sin identificador sincronizado ni se abre
      // el diálogo — la op nacería con entrenador='' y
      // el servidor la rechazaría tras anunciar
      // «registrado» en falso (caso del puente
      // 2026-10-26). El servicio trae la misma guarda
      // como última palabra (registrar()).
      if (persona.id.trim().isEmpty) {
        mostrarSnack(context,
            'Aún no se sincronizó el identificador de '
            '${persona.nombre}: sincroniza y vuelve a '
            'intentarlo.',
            significado: SignificadoChip.alerta);
        return;
      }
      // 1.25 T118 (F2-23): el diálogo es un StatefulWidget
      // propio con DialogoApp (antes AlertDialog +
      // StatefulBuilder en línea); posee y dispone sus
      // controladores y devuelve los datos en un record. Las
      // gavetas salen de las personas conocidas de la foto
      // (antes 'duany'/'gabriel' escritos a mano: tercer
      // sitio de la misma lista, F2-14).
      // 20×20 T5 · S08-36: las gavetas del diálogo son
      // SOLO personas con telegramId (la gaveta exige el
      // identificador al guardar: ofrecer a quien no lo
      // tiene era fabricar un error al final del flujo).
      final gavetas = <({String username, String nombre})>[
        for (final e in fotoPersonas.entries)
          if (e.value.telegramId != null)
            (username: e.key, nombre: e.value.nombre),
      ];
      if (!gavetas.any((g) => g.username == ent) &&
          persona.telegramId != null) {
        gavetas.add((username: ent, nombre: persona.nombre));
      }
      // La gaveta inicial es una de las ofrecidas: si el
      // propio entrenador no tiene identificador, nace en
      // la primera gaveta válida, no fuera de la lista.
      final gavetaInicialReg = gavetas.any((g) => g.username == ent)
          ? ent
          : (gavetas.isNotEmpty ? gavetas.first.username : ent);
      // 1.32 (Fase 3 — Momento 3B): el neto vivo del
      // mes en curso de ESTE entrenador, con la misma
      // fórmula de la foto del cierre (totalVivo contra
      // G-40): base del mes + su bono + su comisión −
      // sus adelantos ya dados − su deuda entrante. Es
      // el techo blando del aviso del diálogo.
      final libroEnt = _libroMes[ent];
      // 1.49 (A9e-07): el ensamblado sale de
      // NominaCalc.filaViva.
      // P-GES-32 (GES-204 A-08): para la vista 'mi' el
      // bono es el de «ambos» contado una vez, como en la
      // liquidación — _bonoPara('mi') no resolvía la
      // clave y el aviso de exceso comparaba contra otra
      // cifra (la rama 'mi' vive ahora en filaViva).
      final nominaAcumuladaEnt = NominaCalc.filaViva(
        base: _clientesPagados * _tarifa,
        bonos: _bonos,
        ent: ent,
        comision: _comisionDosis[ent]?.total ?? 0,
        adelantos: libroEnt?.adelantos,
        deudaEntrante: libroEnt?.deudaEntrante,
      ).total;
      // P-GES-32 (GES-205 A-05/B-02): el adelanto se fecha
      // SOLO dentro del mes cargado — es el mes abierto
      // que esta pantalla está operando; fechar en un mes
      // ya liquidado dejaba el apunte contra una foto
      // cerrada y el servicio lo rechazaba al final.
      final partesPref = _prefVigente.split('-');
      final anioPref = int.parse(partesPref[0]);
      final mesPref = int.parse(partesPref[1]);
      final primerDiaMes = DateTime(anioPref, mesPref, 1);
      final ultimoDiaMes = DateTime(anioPref, mesPref + 1, 0);
      final hoyReg = ahoraHabana();
      final fechaInicialReg = _esMesActual
          ? hoyReg
          : DateTime(anioPref, mesPref, ultimoDiaMes.day);
      final ultimoDiaReg =
          _esMesActual ? hoyReg : ultimoDiaMes;
      final datos = await showDialog<
          ({
            int monto,
            DateTime fecha,
            String nota,
            String metodo,
            String origen,
            String gaveta
          })>(
        context: context,
        builder: (ctx) => _DialogoRegistrarAdelanto(
          nombreEntrenador: persona.nombre,
          gavetaInicial: gavetaInicialReg,
          gavetas: gavetas,
          nominaAcumulada: nominaAcumuladaEnt,
          fechaInicial: fechaInicialReg,
          primerDia: primerDiaMes,
          ultimoDia: ultimoDiaReg,
        ),
      );
      if (datos == null) return;
      final gavetaPersona = fotoPersonas[datos.gaveta];
      // 1.27: si el servicio corta el registro (sin id o
      // sin gaveta para el efectivo de caja), se muestra
      // SU motivo y jamás el «registrado» de éxito.
      try {
        await AdelantosService.instance.registrar(
          entrenadorId: persona.id,
          entrenadorNombre: persona.nombre,
          entrenadorTelegramId: persona.telegramId,
          monto: datos.monto,
          fecha: datos.fecha,
          nota: datos.nota,
          metodo: datos.metodo,
          origen: datos.origen,
          // P-GES-32 (GES-205 A-06/B-04): la gaveta SOLO
          // existe con caja del turno + efectivo; con
          // transferencia o fondo del dueño viaja null por
          // construcción (antes la gaveta oculta viajaba
          // igual en el resultado y el registro la pasaba
          // también con fondo_dueno: GES-204 A-10).
          descuentaA: datos.origen == 'caja_turno' &&
                  datos.metodo == 'efectivo'
              ? gavetaPersona?.telegramId
              : null,
        );
      } catch (err) {
        if (mounted) {
          mostrarSnack(
              context,
              mensajeErrorAmable(err),
              significado: SignificadoChip.error);
        }
        return;
      }
      if (mounted) {
        mostrarSnack(context, 'Adelanto registrado', significado: SignificadoChip.exito);
        _cargar();
      }
    } finally {
      _operando = false;
    }
  }
}

/// 1.32 (Oleada 2, Fase 1 — desviación 3): la tarjeta
/// TarjetaNominaEntrenador (v1.3.9, para la Home vieja
/// del entrenador) se retiró: cero llamadores en lib/ y
/// test/ (grep probado al retirarla). El resumen del
/// entrenador vive en MiNominaScreen, su destino de
/// siempre, y en la pestaña «Mi Nómina» del Pilar 4.

/// 1.32 (Oleada 2, Fase 3 — Momento 3B del plano, G-42):
/// el aviso EN VIVO del diálogo de adelantos cuando el
/// monto supera la nómina acumulada del mes: «Este
/// adelanto supera la nómina acumulada de [Nombre] en
/// X CUP; el excedente pasará como deuda arrastrada al
/// próximo mes». [nominaAcumulada] es el neto vivo del
/// mes en curso (NominaCalc.totalVivo con los
/// adelantos ya dados y la deuda entrante: lo que aún
/// puede adelantarse sin arrastrar). Solo aplica con
/// la fecha dentro del mes en curso — las cifras son
/// de este mes; con otra fecha el aviso se apaga en
/// vez de comparar contra el mes equivocado. El
/// aviso NO bloquea: arrastrar deuda es un resultado
/// legítimo y diseñado; solo se advierte antes de
/// guardar. null = sin aviso.
/// 1.39 (G-A-25): ¿la foto FRESCA de la nómina difiere de
/// la que el dueño confirmó en el diálogo de liquidación?
/// Compara el neto Y cada componente (base, bono,
/// comisión, adelantos, deuda entrante y el conteo de
/// clientes que pagaron): si algo cambió entre la carga
/// de pantalla y el «Sí, pagada», el consentimiento fue
/// sobre otra cifra y hay que reconfirmar con la fresca.
/// Tolerancia de centavo por componente. PURA.
bool fotoNominaDifiereDeConfirmada({
  required double baseConfirmada,
  required double bonoConfirmado,
  required double comisionConfirmada,
  required double adelantosConfirmados,
  required double deudaConfirmada,
  required double netoConfirmado,
  required int pagaronConfirmados,
  required double baseFresca,
  required double bonoFresco,
  required double comisionFresca,
  required double adelantosFrescos,
  required double deudaFresca,
  required double netoFresco,
  required int pagaronFrescos,
}) {
  bool distinto(double a, double b) => (a - b).abs() > 0.01;
  return distinto(baseConfirmada, baseFresca) ||
      distinto(bonoConfirmado, bonoFresco) ||
      distinto(comisionConfirmada, comisionFresca) ||
      distinto(adelantosConfirmados, adelantosFrescos) ||
      distinto(deudaConfirmada, deudaFresca) ||
      distinto(netoConfirmado, netoFresco) ||
      pagaronConfirmados != pagaronFrescos;
}

/// P-GES-31 (1.48 · B03-P15): el estado de la nómina de UN
/// entrenador en el mes cargado, derivado de UNA sola regla
/// para la tarjeta, la banda y cualquier otra superficie:
/// abierta / liquidada solo en la cola de este teléfono /
/// liquidada sin foto legible / liquidada y falta el acuse
/// del entrenador / pagada y confirmada. Antes cada rincón
/// componía su verdad (la fila decía «NETO PAGADO» mientras
/// el chip decía «se sincronizará», y la nómina abierta no
/// tenía chip: su estado se infería por ausencia).
enum EstadoNominaMes {
  abierta,
  liquidadaEnCola,
  sinFoto,
  faltaAcuse,
  confirmada,
}

/// La derivación única (PURA): manda el respaldo más débil
/// que exista — lo que solo consta en la cola de este
/// teléfono NO es un hecho del servidor, y una liquidación
/// sin foto legible no puede afirmar sus cifras congeladas.
EstadoNominaMes derivarEstadoNominaMes({
  required bool liquidada,
  required bool pendienteSync,
  required bool conAcuse,
  required bool tieneFoto,
}) {
  if (!liquidada) return EstadoNominaMes.abierta;
  if (pendienteSync) return EstadoNominaMes.liquidadaEnCola;
  if (!tieneFoto) return EstadoNominaMes.sinFoto;
  if (!conAcuse) return EstadoNominaMes.faltaAcuse;
  return EstadoNominaMes.confirmada;
}

/// La palabra del chip de estado (siempre visible: también
/// con la nómina abierta).
String rotuloChipEstadoNomina(EstadoNominaMes e) => switch (e) {
      EstadoNominaMes.abierta => 'Abierta',
      EstadoNominaMes.liquidadaEnCola =>
        'Marcada como pagada · se sincronizará',
      EstadoNominaMes.sinFoto => 'Liquidada · sin foto legible',
      EstadoNominaMes.faltaAcuse => 'Liquidada · falta acuse',
      EstadoNominaMes.confirmada => 'Pagada y confirmada',
    };

SignificadoChip significadoEstadoNomina(EstadoNominaMes e) =>
    switch (e) {
      EstadoNominaMes.confirmada => SignificadoChip.exito,
      EstadoNominaMes.abierta => SignificadoChip.info,
      _ => SignificadoChip.alerta,
    };

/// El rótulo del neto SEGÚN el estado: nunca «PAGADO» a
/// secas de una liquidación que aún solo vive en la cola
/// de este teléfono (GES-203 A-02).
String rotuloNetoEstadoNomina(EstadoNominaMes e) => switch (e) {
      EstadoNominaMes.abierta => 'NETO A PAGAR',
      EstadoNominaMes.liquidadaEnCola => 'NETO MARCADO COMO PAGADO',
      _ => 'NETO PAGADO',
    };

String? avisoAdelantoQueExcedeNomina({
  required String nombreEntrenador,
  required int monto,
  required double nominaAcumulada,
  required bool enMesActual,
}) {
  if (!enMesActual || monto <= nominaAcumulada) return null;
  return 'Este adelanto supera la nómina acumulada de '
      '$nombreEntrenador en ${fmtMonto(monto - nominaAcumulada)} '
      'CUP; el excedente pasará como deuda arrastrada al '
      'próximo mes';
}

/// 20×20 T5 · S08-41: cuánto quedaría de la nómina
/// acumulada tras el adelanto tecleado. PURO. Antes el
/// diálogo solo hablaba con EXCESO (el aviso de arriba) y
/// con un monto válido dentro del acumulado no se veía el
/// restante: teclear dinero a ciegas sobre la cifra que
/// quedaría. null = aún no hay monto que restar.
String? textoRestanteTrasAdelanto({
  required int monto,
  required double nominaAcumulada,
}) {
  if (monto <= 0) return null;
  final restante = nominaAcumulada - monto;
  if (restante >= 0) {
    return 'Tras este adelanto quedarían '
        '${fmtMonto(restante)} CUP de la nómina acumulada.';
  }
  return 'Tras este adelanto la nómina acumulada quedaría '
      'en 0 CUP y ${fmtMonto(-restante)} CUP pasarían como '
      'deuda al próximo mes.';
}

/// 1.25 T118 (F2-23): diálogo «Registrar adelanto» como
/// StatefulWidget propio con DialogoApp: posee y dispone sus
/// controladores, la validación del monto va inline (B6) y la
/// fecha se muestra con fmtFecha. Devuelve los datos en un
/// record o null si se cancela.
class _DialogoRegistrarAdelanto extends StatefulWidget {
  final String nombreEntrenador;
  final String gavetaInicial;
  final List<({String username, String nombre})> gavetas;

  /// 1.32 (Fase 3 — Momento 3B): el neto vivo del mes
  /// en curso del entrenador (contra G-40), para el
  /// aviso en vivo de exceso.
  final double nominaAcumulada;

  /// P-GES-32 (GES-205 A-05/B-02): la fecha nace dentro
  /// del mes abierto que la pantalla opera y el selector
  /// no sale de [primerDia]..[ultimoDia] — antes el rango
  /// era un año deslizante y se podía fechar el adelanto
  /// en un mes ya liquidado.
  final DateTime fechaInicial;
  final DateTime primerDia;
  final DateTime ultimoDia;

  const _DialogoRegistrarAdelanto({
    required this.nombreEntrenador,
    required this.gavetaInicial,
    required this.gavetas,
    required this.nominaAcumulada,
    required this.fechaInicial,
    required this.primerDia,
    required this.ultimoDia,
  });

  @override
  State<_DialogoRegistrarAdelanto> createState() =>
      _DialogoRegistrarAdelantoState();
}

class _DialogoRegistrarAdelantoState
    extends State<_DialogoRegistrarAdelanto> {
  final _montoCtrl = TextEditingController();
  final _notaCtrl = TextEditingController();
  late DateTime _fecha = widget.fechaInicial;
  String _metodo = 'efectivo';
  String _origen = 'caja_turno';
  // 20×20 T5 · S08-39: la gaveta nace VALIDADA contra las
  // ofrecidas (una inicial fuera de la lista cae a la
  // primera válida, no a un valor que el selector no
  // conoce).
  late String _gaveta =
      widget.gavetas.any((g) => g.username == widget.gavetaInicial)
          ? widget.gavetaInicial
          : (widget.gavetas.isNotEmpty
              ? widget.gavetas.first.username
              : widget.gavetaInicial);
  String? _errorMonto;
  // P-GES-32 (GES-205 B-03): con exceso sobre la nómina
  // acumulada, la nota es obligatoria (el exceso pasa
  // como deuda y queda explicado).
  String? _errorNota;

  @override
  void dispose() {
    _montoCtrl.dispose();
    _notaCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // 1.32 (Fase 3 — Momento 3B): el aviso de exceso se
    // calcula en CADA repintado (el pad y el selector
    // de fecha hacen setState al cambiar): es el
    // «calcula en vivo» del plano.
    // P-GES-32: la fecha ya no puede salir del mes de las
    // cifras (el selector está acotado a ese mes), así que
    // el aviso de exceso compara siempre contra el mes
    // correcto — antes se apagaba al mirar un mes pasado
    // abierto porque la comparación era contra el mes del
    // reloj.
    final avisoExceso = avisoAdelantoQueExcedeNomina(
      nombreEntrenador: widget.nombreEntrenador,
      monto: int.tryParse(_montoCtrl.text.trim()) ?? 0,
      nominaAcumulada: widget.nominaAcumulada,
      enMesActual: true,
    );
    // S08-41: el restante se ve SIEMPRE que hay monto
    // tecleado, no solo cuando hay exceso.
    final restanteTxt = textoRestanteTrasAdelanto(
      monto: int.tryParse(_montoCtrl.text.trim()) ?? 0,
      nominaAcumulada: widget.nominaAcumulada,
    );
    return DialogoApp(
      titulo: 'Adelanto a ${widget.nombreEntrenador}',
      iconoTitulo: Icons.payments_rounded,
      contenido: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // P-GES-32 (GES-205 B-02): el resumen del mes
            // elegido va DELANTE: cuánto lleva acumulado
            // este entrenador antes de teclear el adelanto.
            Text(
              'Nómina acumulada del mes: '
              '${fmtMonto(widget.nominaAcumulada)} CUP '
              '(base + bono + comisión − adelantos − deuda).',
              style: AppTexto.secundario,
            ),
            if (restanteTxt != null) ...[
              const SizedBox(height: 4),
              Text(restanteTxt, style: AppTexto.secundario),
            ],
            const SizedBox(height: 12),
            // 1.32 (O2F2, Pieza 4): el adelanto se teclea con
            // el pad en modo ENTERO («pesos enteros» de
            // siempre); la validación de Registrar queda
            // donde estaba.
            CampoMontoPad(
              etiqueta: 'Monto (CUP entero)',
              valor: _montoCtrl.text,
              sufijo: 'CUP',
              onTap: () async {
                final v = await mostrarHojaMontoPad(
                  context,
                  titulo: 'Monto del adelanto (CUP)',
                  valorInicial: _montoCtrl.text,
                  sufijo: 'CUP',
                  decimales: false,
                );
                if (v == null || !mounted) return;
                _montoCtrl.text = v;
                setState(() => _errorMonto = null);
              },
            ),
            if (_errorMonto != null) ...[
              const SizedBox(height: 8),
              ErrorInline(_errorMonto!),
            ],
            if (avisoExceso != null) ...[
              const SizedBox(height: 8),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Icon(Icons.warning_amber_rounded,
                      size: 18, color: AppColores.alerta),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      avisoExceso,
                      style: AppTexto.metadato.copyWith(
                          color: AppColores.alertaTexto(context)),
                    ),
                  ),
                ],
              ),
            ],
            const SizedBox(height: 12),
            Row(
              children: [
                const Text('Fecha: '),
                TextButton(
                  onPressed: () async {
                    // P-GES-32: el selector vive dentro del
                    // mes abierto (primerDia..ultimoDia de
                    // la pantalla), no un año deslizante.
                    final f = await showDatePicker(
                      context: context,
                      initialDate: _fecha,
                      firstDate: widget.primerDia,
                      lastDate: widget.ultimoDia,
                    );
                    if (f != null) {
                      setState(() => _fecha = f);
                    }
                  },
                  child: Text(fmtFecha(_fecha.toIso8601String())),
                ),
              ],
            ),
            Text('Método',
                style: AppTexto.metadato.copyWith(fontWeight: FontWeight.w700)),
            Wrap(
              spacing: 8,
              children: [
                ChoiceChip(
                  label: const Text('Efectivo'),
                  selected: _metodo == 'efectivo',
                  onSelected: (_) =>
                      setState(() => _metodo = 'efectivo'),
                ),
                ChoiceChip(
                  label: const Text('Transferencia'),
                  selected: _metodo == 'transferencia',
                  onSelected: (_) =>
                      setState(() => _metodo = 'transferencia'),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text('¿De dónde sale?',
                style: AppTexto.metadato.copyWith(fontWeight: FontWeight.w700)),
            Wrap(
              spacing: 8,
              children: [
                ChoiceChip(
                  label: const Text('Caja del turno'),
                  selected: _origen == 'caja_turno',
                  onSelected: (_) =>
                      setState(() => _origen = 'caja_turno'),
                ),
                ChoiceChip(
                  label: const Text('Mi bolsillo'),
                  selected: _origen == 'fondo_dueno',
                  onSelected: (_) =>
                      setState(() => _origen = 'fondo_dueno'),
                ),
              ],
            ),
            if (_origen == 'caja_turno' && _metodo == 'efectivo') ...[
              const SizedBox(height: 8),
              const Text('Sale de la gaveta de:',
                  style: AppTexto.metadato),
              SelectorIron<String>(
                valor: _gaveta,
                tituloPanel: 'Sale de la gaveta de',
                opciones: [
                  for (final g in widget.gavetas)
                    OpcionSelector(g.username, g.nombre),
                ],
                // S08-39: un null del selector conserva la
                // gaveta actual, no revierte a la inicial.
                alCambiar: (v) =>
                    setState(() => _gaveta = v ?? _gaveta),
              ),
              const Text(
                'Ese dinero ya no estará en su «pendiente a '
                'entregar»: cuadra con su arqueo.',
                style: AppTexto.metadato,
              ),
            ],
            const SizedBox(height: 12),
            TextField(
              controller: _notaCtrl,
              maxLength: 80,
              decoration: InputDecoration(
                  labelText: avisoExceso != null
                      ? 'Nota (obligatoria con exceso)'
                      : 'Nota (opcional)',
                  errorText: _errorNota),
              onChanged: (_) {
                if (_errorNota != null) {
                  setState(() => _errorNota = null);
                }
              },
            ),
          ],
        ),
      acciones: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancelar'),
        ),
        FilledButton(
          onPressed: () {
            final monto = int.tryParse(_montoCtrl.text.trim());
            if (monto == null || monto <= 0) {
              setState(() => _errorMonto =
                  'Monto inválido: entero mayor que 0');
              return;
            }
            // P-GES-32 (GES-205 B-03): el exceso sobre la
            // nómina acumulada se confirma de forma
            // expresa: sin nota que lo explique no se
            // registra (el excedente pasa como deuda al
            // mes siguiente y queda el porqué).
            if (avisoExceso != null &&
                _notaCtrl.text.trim().isEmpty) {
              setState(() => _errorNota =
                  'Este adelanto supera la nómina acumulada: '
                  'escribe una nota que explique el exceso.');
              return;
            }
            Navigator.of(context).pop((
              monto: monto,
              fecha: _fecha,
              nota: _notaCtrl.text,
              metodo: _metodo,
              origen: _origen,
              gaveta: _gaveta,
            ));
          },
          child: const Text('Registrar'),
        ),
      ],
    );
  }
}

/// (1.30 D4 · UI130-12) Hoja para agregar un bono de
/// nómina: dueña de sus controladores y de la selección
/// de entrenador (la regla de la casa para hojas con
/// campos), raíz HojaAccion del kit (D3). La validación
/// del monto usa la misma regla y el mismo mensaje que
/// tenía el formulario en línea (montoTolerante: un
/// 'Infinity'/'NaN' pegado no pasa); el guardado lo
/// ejecuta la pantalla vía [alGuardar], que conserva
/// las guardas de dueño, doble toque y mes liquidado.
/// El monto admite negativos (un bono de -500
/// descuenta), por eso el campo es CampoTexto con
/// teclado con signo y no CampoMoneda: el formateador
/// del kit rechaza el signo.
class HojaAgregarBono extends StatefulWidget {
  final Future<bool> Function({
    required String entrenador,
    required double monto,
    required String nota,
    // 1.50 A9a-23: uuid del intento de guardado en curso.
    String? tokenIntento,
  }) alGuardar;

  /// 1.41 (G41): destino preseleccionado al abrir la
  /// hoja; sin él, «Ambos».
  final String? entrenadorInicial;

  /// P-GES-32 (GES-205 A-09/B-05): los destinos salen de
  /// la foto de personas del mes (la pantalla los pasa);
  /// sin lista, la hoja cae a los dos entrenadores de
  /// siempre. El inicial se valida contra las opciones:
  /// uno que no está entre ellas no se preselecciona.
  final List<({String valor, String etiqueta})>? destinos;

  const HojaAgregarBono(
      {super.key,
      required this.alGuardar,
      this.entrenadorInicial,
      this.destinos});

  @override
  State<HojaAgregarBono> createState() => _HojaAgregarBonoState();
}

class _HojaAgregarBonoState extends State<HojaAgregarBono> {
  final _montoCtrl = TextEditingController();
  final _notaCtrl = TextEditingController();
  late final List<({String valor, String etiqueta})> _destinos =
      widget.destinos ??
          const [
            (valor: 'duany', etiqueta: 'Duany'),
            (valor: 'gabriel', etiqueta: 'Gabriel'),
          ];
  // S08-38: nullable — un inicial fuera de los destinos
  // queda SIN destino hasta que el dueño elija, no cae a
  // «Ambos» en silencio.
  late String? _entrenador = _destinoValido(widget.entrenadorInicial);
  // 1.50 A9a-23: token del intento de guardado de ESTA hoja.
  final _tokenIntento = TokenIntentoGuardado();
  bool _guardando = false;

  String? _destinoValido(String? v) {
    // Sin preselección pedida, manda el «Ambos» declarado
    // de la hoja; un inicial NOMBRADO que ya no está entre
    // los destinos devuelve null (sin destino), nunca un
    // «Ambos» inventado.
    if (v == null) return 'ambos';
    if (v == 'ambos' || _destinos.any((d) => d.valor == v)) return v;
    return null;
  }

  /// P-GES-32 (GES-205 A-08): un monto negativo no es un
  /// bono: es un descuento, y la hoja lo titula como tal.
  bool get _esDescuento =>
      (NominaCalc.montoTolerante(
              _montoCtrl.text.trim().replaceAll(',', '.')) ??
          0) <
      0;

  @override
  void initState() {
    super.initState();
    // El título y el pie reaccionan al signo mientras se
    // teclea (bono ↔ descuento).
    _montoCtrl.addListener(_alTeclearMonto);
  }

  void _alTeclearMonto() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _montoCtrl.removeListener(_alTeclearMonto);
    _montoCtrl.dispose();
    _notaCtrl.dispose();
    super.dispose();
  }

  Future<void> _guardar() async {
    if (_guardando) return;
    final texto = _montoCtrl.text.trim().replaceAll(',', '.');
    // Autoauditoría 1.22 #1: montoTolerante (N-2) en vez
    // del tryParse crudo, la misma regla del formulario
    // en línea que esta hoja sustituye.
    // P-GES-32 (GES-205 A-07): lo vacío/ilegible y el cero
    // ya no van por el mismo camino: cada uno dice lo suyo.
    final monto = NominaCalc.montoTolerante(texto);
    if (monto == null) {
      mostrarSnack(context, 'Escribe el monto del bono',
          significado: SignificadoChip.alerta);
      return;
    }
    if (monto == 0) {
      mostrarSnack(context, 'El monto no puede ser cero',
          significado: SignificadoChip.alerta);
      return;
    }
    // Captura síncrona de la nota y del destino antes
    // del primer await (Pasada 2 de Argón, 1.20: con la
    // captura tras el await, un doble toque duplicaba).
    final nota = _notaCtrl.text.trim();
    // P-GES-32 (GES-205 B-06): un descuento sin motivo no
    // se guarda: la nota es obligatoria en negativo.
    if (monto < 0 && nota.isEmpty) {
      mostrarSnack(context,
          'Un descuento necesita una nota que explique el motivo',
          significado: SignificadoChip.alerta);
      return;
    }
    final entrenador = _entrenador;
    // S08-38: sin destino válido no se guarda — el dueño
    // elige; el bono no cae a «Ambos» por la puerta de
    // atrás.
    if (entrenador == null) {
      mostrarSnack(context,
          'El destino que traía esta hoja ya no está entre '
          'las personas: elige el destino antes de guardar.',
          significado: SignificadoChip.alerta);
      return;
    }
    setState(() => _guardando = true);
    try {
      // 1.50 A9a-23: el intento nace aquí; un reintento
      // tras un fallo ambiguo reutiliza el MISMO token (el
      // bono no se duplica) y el éxito lo rota.
      final ok = await widget.alGuardar(
          entrenador: entrenador,
          monto: monto,
          nota: nota,
          tokenIntento: _tokenIntento.tomar());
      if (ok) _tokenIntento.rotar();
      if (ok && mounted) Navigator.of(context).pop();
    } catch (e) {
      // P-GES-32 (GES-205 A-04): el guardado que LANZA ya
      // no deja la hoja abierta en silencio: se dice que
      // no se guardó y por qué.
      AppLog.error('nomina', 'hoja_bono_guardar_fallo', d: '$e');
      if (mounted) {
        mostrarSnack(context,
            'No se pudo guardar: ${mensajeErrorAmable(e)}',
            significado: SignificadoChip.error);
      }
    } finally {
      if (mounted) setState(() => _guardando = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final esDescuento = _esDescuento;
    return HojaAccion(
      titulo: esDescuento ? 'Registrar descuento' : 'Agregar bono',
      icono: esDescuento
          ? Icons.remove_circle_outline_rounded
          : Icons.star_rounded,
      cuerpo: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Selector de entrenador (el mismo del
          // formulario en línea), con los destinos de la
          // foto de personas que pasa la pantalla.
          SelectorIronForm<String>(
            valorInicial: _entrenador,
            etiqueta: 'Para',
            opciones: [
              const OpcionSelector('ambos', 'Ambos'),
              for (final d in _destinos)
                OpcionSelector(d.valor, d.etiqueta),
            ],
            // S08-38: un null del selector conserva el
            // destino actual, no lo revierte a «Ambos».
            alCambiar: (v) =>
                setState(() => _entrenador = v ?? _entrenador),
          ),
          if (_entrenador == null) ...[
            const SizedBox(height: 4),
            Text(
              'Sin destino: el que traía la hoja ya no está '
              'entre las personas. Elige uno para guardar.',
              style: AppTexto.secundario.copyWith(
                  color: AppColores.alertaTexto(context)),
            ),
          ],
          const SizedBox(height: 8),
          CampoTexto(
            controller: _montoCtrl,
            teclado: const TextInputType.numberWithOptions(
                decimal: true, signed: true),
            hint: 'Monto en CUP (Ej: 2000 o -500)',
            icono: Icons.payments_rounded,
          ),
          const SizedBox(height: 8),
          CampoTexto(
            controller: _notaCtrl,
            hint: esDescuento
                ? 'Nota: por qué se descuenta (obligatoria)...'
                : 'Nota: por qué se otorga...',
            icono: Icons.note_rounded,
            maxLineas: 2,
          ),
        ],
      ),
      pie: Row(
        children: [
          Expanded(
            child: OutlinedButton(
              onPressed: _guardando
                  ? null
                  : () => Navigator.of(context).maybePop(),
              child: const Text('Cancelar'),
            ),
          ),
          const SizedBox(width: AppEspacio.md),
          Expanded(
            child: BotonPrimario(
              texto: esDescuento ? 'Guardar descuento' : 'Guardar bono',
              icono: Icons.add_rounded,
              cargando: _guardando,
              onPressed: _guardando ? null : _guardar,
            ),
          ),
        ],
      ),
    );
  }
}
