/// 1.32 «Mostrador Táctico» — la bandeja «Por Decidir» del
/// Pilar 1 (solo dueño), bajo la COMPUERTA 1 del veredicto
/// g132, que aquí se cumple al pie de la letra:
///
/// - Pinta en el frame 1 con fuentes LOCALES (las
///   incidencias llegan del estado de Home, que ya las
///   contó en local; congelaciones del espejo local con
///   su triestado; arqueos del libro local) MÁS la última
///   FOTO PERSISTIDA de los contadores remotos. (1.39:
///   rellenos y adelantos ya no son de esta bandeja —
///   viven solo en el Buzón; decisión de Jc 2026-11-22.)
/// - Las remotas (Vales, Plus y Comunidad) se refrescan
///   DETRÁS, cada una con su timeout de 12 s y guarda de
///   generación; al verificar, la foto persistida se
///   renueva. (20×20 T3 · S01-224: la cabecera prometía
///   una cuarta fuente —«Solicitudes de invitados»— que
///   el modelo nunca conoció: las remotas son TRES.)
/// - Error ≠ vacío, jamás: si una fuente remota devuelve
///   null (sin conexión o respuesta degradada), la bandeja
///   lo dice UNA vez en su línea «Bandejas sin verificar —
///   sin conexión» (1.35 M-3: fuera las cuatro filas altas
///   repitiendo «sin verificar»; con foto, la línea nombra
///   la foto y cuántas quedan sin verificar). La frase
///   «0 pendientes / Todo al día» SOLO sale si TODAS las
///   fuentes — locales y remotas — verificaron y suman 0.
library;

import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../congelaciones_gestion.dart';
import '../localdb.dart';
import '../negocio.dart';
import '../plus_reportes.dart';
import '../tiempo.dart';
import 'componentes.dart';
import 'congelaciones.dart';
import 'diseno.dart';
import 'hoja_liquidar.dart';
import 'hoja_liquidar_arqueo.dart';
import 'incidencias/lista_incidencias.dart';
import 'panel_comunidad.dart';
import 'panel_premios.dart';
import 'panel_premios_hub.dart';
import 'reportes_plus.dart';
import 'suplementos.dart';

/// Conteos remotos de la bandeja: null en un campo = esa
/// fuente NO se pudo verificar (sin conexión o degradada).
class ConteosRemotosPorDecidir {
  final int? vales;
  final int? plus;
  final int? comunidad;

  const ConteosRemotosPorDecidir({this.vales, this.plus, this.comunidad});

  bool get todasVerificadas =>
      vales != null && plus != null && comunidad != null;

  int get sumaVerificada => (vales ?? 0) + (plus ?? 0) + (comunidad ?? 0);

  Map<String, dynamic> aJson() => {
        if (vales != null) 'v': vales,
        if (plus != null) 'p': plus,
        if (comunidad != null) 'c': comunidad,
      };

  static ConteosRemotosPorDecidir desdeJson(Map<String, dynamic> j) {
    int? n(String k) => (j[k] as num?)?.toInt();
    return ConteosRemotosPorDecidir(
      vales: n('v'),
      plus: n('p'),
      comunidad: n('c'),
    );
  }
}

/// La foto persistida de las remotas (SharedPreferences):
/// lo último verificado, con su hora habanera.
class FotoRemotaPorDecidir {
  final ConteosRemotosPorDecidir conteos;
  final DateTime hora;

  const FotoRemotaPorDecidir(this.conteos, this.hora);
}

/// P-GES-90 (A-16): parseo DEFENSIVO de un importe de la
/// ruta de dinero — la fila de arqueo llega como
/// `Map<String, dynamic>` sin tipar y un valor en texto o
/// ausente NO puede reventar el build: num pasa, texto
/// numérico se parsea.
/// 20×20 T3 · S01-227: lo no parseable vale NULL («no
/// consta»), NO 0 — el 0 de antes era indistinguible del
/// cero verificado y la pintura afirmaba un importe que
/// nadie había comprobado. La acción de liquidar sigue
/// releyendo en su hoja, no usa esta cifra.
double? montoArqueoPorDecidir(dynamic v) {
  if (v is num) return v.isFinite ? v.toDouble() : null;
  if (v is String) {
    final n = double.tryParse(v.trim().replaceAll(',', '.'));
    return (n != null && n.isFinite) ? n : null;
  }
  return null;
}

/// 20×20 T3 · S01-227: el subtítulo de la fila de arqueo
/// — los importes conocidos se pintan; si alguno no
/// consta, la fila lo dice («Importe sin verificar») en
/// vez de pintar un cero fingido o un subtítulo vacío.
String subtituloArqueoPorDecidir(Map<String, dynamic> e) {
  final cup = montoArqueoPorDecidir(e['cup']);
  final usd = montoArqueoPorDecidir(e['usd']);
  return [
    if (cup != null && cup > 0) '${fmtMonto(cup)} CUP',
    if (usd != null && usd > 0) '${fmtMonto(usd)} USD',
    if (cup == null || usd == null) 'Importe sin verificar',
  ].join(' · ');
}

const _kFotoPorDecidir = 'pordecidir_foto_remota_v1';

Future<FotoRemotaPorDecidir?> leerFotoPorDecidir() async {
  try {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_kFotoPorDecidir);
    if (raw == null || raw.isEmpty) return null;
    final j = jsonDecode(raw) as Map<String, dynamic>;
    final hora = DateTime.tryParse('${j['ts'] ?? ''}');
    if (hora == null) return null;
    return FotoRemotaPorDecidir(
      ConteosRemotosPorDecidir.desdeJson(j),
      hora,
    );
  } catch (_) {
    return null;
  }
}

Future<void> guardarFotoPorDecidir(ConteosRemotosPorDecidir c) async {
  try {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _kFotoPorDecidir,
      jsonEncode({...c.aJson(), 'ts': isoHabana(ahoraHabana())}),
    );
  } catch (_) {}
}

/// Titular de la bandeja (PURO, testeable): la regla de oro
/// de la Compuerta 1 vive aquí — «Todo al día» exige que
/// TODO haya verificado y sume 0.
({String titular, bool todoAlDia}) titularPorDecidir({
  required int locales,
  required ConteosRemotosPorDecidir remotasEfectivas,
  required bool remotasVerificadasAhora,
  // 1.39 (Argón M1-03e): el titular también escucha a las
  // fuentes LOCALES y a los arqueos. Antes los fallos
  // locales entraban al total como 0 sin que la función lo
  // supiera y los arqueos nunca sumaban: el titular podía
  // afirmar «Todo al día» con una lectura local fallida o
  // con efectivo esperando liquidación en la misma
  // bandeja. [localesOk] = todas las lecturas locales
  // (congelaciones, catálogo, arqueos) leyeron de verdad;
  // [arqueos] = arqueos pendientes de liquidar, que SON
  // decisiones pendientes y suman al total.
  // 20×20 T3 · S01-223: los tres parámetros son
  // OBLIGATORIOS — con los defaults de antes
  // (localesOk=true, incidenciasVerificadas=true,
  // arqueos=0), quien omitiera una fuente obtenía un
  // «Todo al día» gratis. Cada llamador declara sus
  // fuentes a conciencia.
  required bool localesOk,
  required int arqueos,
  // P-GES-90 (A-02): las INCIDENCIAS también son una fuente:
  // «Todo al día» exige que Home las haya verificado en su
  // última carga — antes el titular no las escuchaba y podía
  // afirmar el cero con las incidencias sin verificar y el
  // resto en 0 (patrón P-GES-08: «al día» solo con TODAS las
  // fuentes verificadas).
  required bool incidenciasVerificadas,
}) {
  // 20×20 T3 · S01-225: el titular no se fía solo del
  // bool: las remotas efectivas deben estar TODAS
  // presentes — un null sumado como 0 en
  // sumaVerificada con el bool en true afirmaba el
  // cero sin verificar.
  final remotasOk =
      remotasVerificadasAhora && remotasEfectivas.todasVerificadas;
  final total = locales + arqueos + remotasEfectivas.sumaVerificada;
  if (remotasOk && localesOk && incidenciasVerificadas && total == 0) {
    return (titular: 'Todo al día · 0 decisiones pendientes', todoAlDia: true);
  }
  if (total == 0) {
    // Hay locales en 0 pero alguna remota no verificó: el
    // titular NO puede afirmar el cero.
    return (titular: 'Por decidir', todoAlDia: false);
  }
  // F2G-27: con alguna fuente sin verificar, el positivo se
  // cualifica — «al menos N» — porque el total real puede
  // ser mayor; la cifra exacta solo se afirma verificada.
  if (!remotasOk) {
    return (
      titular: total == 1
          ? 'Al menos 1 decisión pendiente'
          : 'Al menos $total decisiones pendientes',
      todoAlDia: false,
    );
  }
  return (
    titular: total == 1 ? '1 decisión pendiente' : '$total decisiones pendientes',
    todoAlDia: false,
  );
}

/// Fusión POR FUENTE de la foto (PURA, testeable) —
/// 1.32 (Oleada 2, Fase 0; refinamiento del Defecto 1 de
/// la Oleada 1 que pide el veredicto de g132dis_): cada
/// fuente conserva SU último valor verificado en la foto
/// persistida hasta que ESA fuente vuelva a verificar: un
/// éxito parcial (1 de 3) actualiza esa 1 y jamás machaca
/// las otras 2 con null/0. [verificadoAhora] dice si la
/// corrida trajo al menos un valor nuevo: SOLO entonces la
/// foto se renueva — con 0 verificadas, ni los valores ni
/// la HORA de la foto se tocan (una hora fresca sobre una
/// foto vieja fingiría una verificación que no ocurrió).
({ConteosRemotosPorDecidir conteos, bool verificadoAhora})
    fusionarFotoPorDecidir(
        ConteosRemotosPorDecidir? previa, ConteosRemotosPorDecidir ahora) {
  final verificadoAhora = ahora.vales != null ||
      ahora.plus != null ||
      ahora.comunidad != null;
  return (
    conteos: ConteosRemotosPorDecidir(
      vales: ahora.vales ?? previa?.vales,
      plus: ahora.plus ?? previa?.plus,
      comunidad: ahora.comunidad ?? previa?.comunidad,
    ),
    verificadoAhora: verificadoAhora,
  );
}

/// 1.48 (F3B-36, PURO, testeable): ¿el bloque «Para
/// decidir ahora» tiene algo que pintar? Lo forman las
/// fuentes que SUMAN al titular de F2G-27 (arqueos,
/// incidencias, Plus, congelaciones, vales y reportes de
/// Comunidad) y las líneas de error de SUS lecturas
/// locales — una sección vacía no se pinta, ni su titular.
bool bloqueDecidirVisiblePorDecidir({
  required int arqueos,
  required bool arqueosOk,
  required int incidencias,
  required bool incidenciasSinVerificar,
  required int? plus,
  required int? congelaciones,
  required bool congelacionesOk,
  required int? vales,
  required int? comunidad,
}) =>
    arqueos > 0 ||
    !arqueosOk ||
    incidencias > 0 ||
    incidenciasSinVerificar ||
    (plus ?? 0) > 0 ||
    !congelacionesOk ||
    (congelaciones ?? 0) > 0 ||
    (vales ?? 0) > 0 ||
    (comunidad ?? 0) > 0;

/// 1.48 (F3B-36, PURO, testeable): ¿el bloque «Solo para
/// revisar» tiene algo que pintar? Lo forman las fuentes
/// INFORMATIVAS — hoy las alertas de catálogo, que la
/// pieza 6 de la 1.41 ya separó del total de acción
/// porque no exigen la mano del dueño — y la línea de
/// error de su lectura local.
bool bloqueRevisarVisiblePorDecidir({
  required int alertasCatalogo,
  required bool catalogoOk,
}) =>
    !catalogoOk || alertasCatalogo > 0;

/// 1.48 (F3B-36): el titular de un bloque de la bandeja.
/// Solo se compone cuando el bloque tiene algo que
/// pintar (las guardas bloqueDecidirVisiblePorDecidir /
/// bloqueRevisarVisiblePorDecidir mandan).
Widget titularBloquePorDecidir(String texto) => Padding(
      padding: const EdgeInsets.only(
          top: AppEspacio.sm, bottom: AppEspacio.xs),
      child: Text(texto,
          style:
              AppTexto.subtitulo.copyWith(fontWeight: AppPesos.bold)),
    );

/// Las remotas reales: cualquier fallo o degradación
/// devuelve null en SU campo (las demás no se contaminan).
/// El timeout de 12 s NO se reaplica aquí a propósito:
/// cada servicio ya lo lleva dentro (la unificación del
/// Escalón 2 sobre el propio PostgrestBuilder), y apilar
/// un segundo timeout sobre un builder de postgrest deja
/// su error tardío sin escucha — medido en la costura de
/// la oleada: el error escapaba como no manejado aunque el
/// valor volviera null correctamente. La guarda de
/// generación de la bandeja cubre las llegadas viejas.
Future<ConteosRemotosPorDecidir> cargarRemotasPorDecidir() async {
  Future<int?> tolerante(Future<int?> Function() f) async {
    try {
      return await f();
    } catch (_) {
      return null;
    }
  }

  final r = await Future.wait<int?>([
    tolerante(() => contarValesPorAprobar()),
    tolerante(() async =>
        (await PlusReportesService().pendientes()).length),
    tolerante(() => contarReportesComunidadNuevos()),
  ]);
  return ConteosRemotosPorDecidir(
      vales: r[0], plus: r[1], comunidad: r[2]);
}

class BandejaPorDecidir extends StatefulWidget {
  /// Conteos locales que Home ya calculó (incidencias del
  /// espejo local).
  ///
  /// 1.39 (principal nueva — DECISIÓN DE JC, 2026-11-22):
  /// los conteos de rellenos y adelantos SALEN de la
  /// bandeja: «Pomos por rellenar» y «Adelantos por
  /// responder» viven SOLO en el Buzón de la principal,
  /// con los mismos conteos del mismo ConteoBuzon. La
  /// bandeja ya no los recibe, no los suma y no pinta
  /// sus filas — el mismo pendiente no se anuncia dos
  /// veces en la misma pantalla.
  final int incidencias;

  /// Navegación a pantallas sueltas (el _ir de Home).
  final void Function(Widget pantalla) onIr;

  /// Cargadores inyectables (tests); null = los reales.
  final Future<ConteosRemotosPorDecidir> Function()? cargarRemotas;
  final Future<({bool ok, int pendientes})> Function()?
      cargarCongelaciones;
  final Future<List<Map<String, dynamic>>> Function()? cargarArqueos;

  /// 1.32 (Fase 3 — Momento 4, 5º): alertas de catálogo
  /// locales (stock crítico o precio sin fijar).
  final Future<int> Function()? cargarCatalogo;

  /// Campo 1.35 (2026-11-17): modo embebida — sin
  /// tarjeta ni cabecera propias: solo las filas, para
  /// vivir dentro de la tarjeta única de la Zona 2 del
  /// Mostrador (la acción junta en una sola tarjeta,
  /// composición aprobada por Jc). Sin nada visible,
  /// no pinta nada.
  final bool embebida;

  /// Avisa al contenedor cuando la bandeja pasa a
  /// tener —o deja de tener— algo visible (filas,
  /// arqueos, errores de lectura o la línea de «sin
  /// verificar»), para que la tarjeta que la acoge
  /// exista solo si hay algo que decir.
  final ValueChanged<bool>? alCambiarContenido;

  /// E3-G (G-A, 2026-11-27): avisa al contenedor el
  /// TOTAL de decisiones pendientes verificadas (el
  /// mismo totalPd del titular: locales + arqueos +
  /// remotas verificadas), para que la cabecera del
  /// bloque Acción de la principal («N cosas te
  /// esperan») sume lo que de verdad espera la mano
  /// sin duplicar la foto de la bandeja en Home. Solo
  /// avisa en los cambios, como [alCambiarContenido].
  final ValueChanged<int>? alCambiarConteo;

  /// 1.41 (pieza 6, veredicto de campo de Jc
  /// 2026-11-30): el total de ACCIÓN — el mismo
  /// totalPd MENOS las alertas de catálogo (stock o
  /// precio), que son informativas: viven en su fila
  /// de la bandeja pero no exigen la mano del dueño.
  /// Es el sumando que la cabecera «N cosas te
  /// esperan» del Mostrador debe usar para no gritar
  /// un número falso (el «72» de la captura: 16 de
  /// catálogo + 56 de WhatsApp, ninguno accionable).
  /// Si la lectura del catálogo falló, sus alertas ya
  /// no sumaban en totalPd y no se resta nada. Solo
  /// avisa en los cambios, como [alCambiarConteo].
  final ValueChanged<int>? alCambiarConteoAccion;

  /// 1.39 (Argón M1-02): canal Home→bandeja para ordenar
  /// una recarga. La bandeja vive anclada con GlobalKey y
  /// su State sobrevive toda la sesión: sin esta orden,
  /// sus conteos quedaban con la foto del arranque tras un
  /// pull-to-refresh, una sync o el regreso de una
  /// pantalla de decisión. Home incrementa el tick al
  /// final de cada carga buena y la bandeja, en
  /// didUpdateWidget, relee sus locales y refresca las
  /// remotas.
  final int refrescoTick;

  /// 1.39 (Argón M1-02): aviso bandeja→Home de que una
  /// liquidación hecha DESDE la bandeja cambió el dinero:
  /// Home recarga su Zona 1 («Por recoger») en el acto, sin
  /// esperar a la próxima carga.
  final VoidCallback? alMutarArqueo;

  /// 1.39 (Argón M1-03b): el conteo de incidencias que
  /// trae Home no se pudo leer en su última carga (la
  /// cifra que se enseña es la última buena, no un cero
  /// verificado): la bandeja lo dice con su línea de
  /// error local, como hace con congelaciones y catálogo.
  final bool incidenciasSinVerificar;

  const BandejaPorDecidir({
    super.key,
    required this.incidencias,
    required this.onIr,
    this.cargarRemotas,
    this.cargarCongelaciones,
    this.cargarArqueos,
    this.cargarCatalogo,
    this.embebida = false,
    this.alCambiarContenido,
    this.alCambiarConteo,
    this.alCambiarConteoAccion,
    this.refrescoTick = 0,
    this.alMutarArqueo,
    this.incidenciasSinVerificar = false,
  });

  @override
  State<BandejaPorDecidir> createState() => _BandejaPorDecidirState();
}

class _BandejaPorDecidirState extends State<BandejaPorDecidir> {
  FotoRemotaPorDecidir? _foto;
  ConteosRemotosPorDecidir? _remotasAhora;
  // (1.36 H-B4 136-887) la verificación remota en curso se
  // anuncia sutil, sin sustituir la foto local.
  bool _verificandoRemotas = false;
  int _gen = 0;
  int? _congelaciones;
  bool _congelacionesOk = true;
  int _alertasCatalogo = 0;
  bool _catalogoOk = true;
  List<Map<String, dynamic>> _arqueos = const [];
  // 1.36 H-B3 (136-808): la lectura de arqueos sellada
  // como las congelaciones y el catálogo — un fallo no se
  // traga dejando la lista anterior (o el vacío) como si
  // fuera la foto de ahora.
  bool _arqueosOk = true;
  // P-GES-90 (A-03): las fuentes locales nacen SIN VERIFICAR
  // (cargando), no «ok con conteo 0»: hasta que la primera
  // carga local termina, el titular no puede afirmar
  // «Todo al día» aunque todo sume 0.
  bool _localesCargando = true;
  // P-GES-90 (A-14): generación de la carga local — las tres
  // lecturas corren en paralelo y publican UNA sola vez; una
  // carga superada no publica nada.
  int _genLocales = 0;
  // P-GES-90 (A-05): una sola hoja de liquidación a la vez,
  // con el botón ocupado mientras tanto.
  bool _liquidandoArqueo = false;
  // Campo 1.35: último «hay contenido» reportado al
  // contenedor (alCambiarContenido), para avisar solo
  // en los cambios.
  bool _contenidoReportado = false;

  /// A10-16·o: la disciplina de reporte a Home —si el
  /// valor cambió, se guarda y se avisa en el siguiente
  /// frame— en un solo helper para los tres canales
  /// (contenido, conteo y conteo de acción).
  void _reportarSiCambio<T>(
      T valor, T ultimo, void Function(T) guardar,
      void Function(T)? reporte) {
    if (reporte == null || valor == ultimo) return;
    guardar(valor);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) reporte(valor);
    });
  }

  // E3-G: último total reportado al contenedor
  // (alCambiarConteo), con la misma disciplina.
  int _conteoReportado = 0;

  // 1.41 (pieza 6): último total de ACCIÓN reportado
  // (alCambiarConteoAccion), con la misma disciplina.
  int _conteoAccionReportado = 0;

  @override
  void initState() {
    super.initState();
    _cargarFotoYRefrescar();
    _cargarLocalesExtra();
  }

  // 1.39 (Argón M1-02): la orden de recarga de Home (el
  // tick sube al final de cada carga buena de la
  // principal: pull-to-refresh, fin de sync, regreso de
  // pantallas). Sin esto, la bandeja solo cargaba en
  // initState y sus conteos envejecían hasta reiniciar
  // la app.
  @override
  void didUpdateWidget(covariant BandejaPorDecidir oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.refrescoTick != oldWidget.refrescoTick) {
      _cargarLocalesExtra();
      _refrescarRemotas();
    }
  }

  Future<void> _cargarFotoYRefrescar() async {
    final foto = await leerFotoPorDecidir();
    if (!mounted) return;
    setState(() => _foto = foto);
    await _refrescarRemotas();
  }

  Future<void> _refrescarRemotas() async {
    final gen = ++_gen;
    if (mounted) setState(() => _verificandoRemotas = true);
    // P-GES-90 (A-13): try/finally — si el cargador lanza o
    // una fuente no vuelve, la bandera de «verificando» baja
    // igual (antes podía quedarse pegada para siempre y la
    // bandeja fingía estar verificando eternamente). La
    // generación blinda también el finally: una carga
    // superada no baja la bandera de la viva.
    late final ConteosRemotosPorDecidir r;
    try {
      r = await (widget.cargarRemotas ?? cargarRemotasPorDecidir)();
    } catch (_) {
      return;
    } finally {
      if (mounted && gen == _gen) {
        setState(() => _verificandoRemotas = false);
      }
    }
    if (!mounted || gen != _gen) return;
    setState(() => _remotasAhora = r);
    // Fusión POR FUENTE (fusionarFotoPorDecidir): un éxito
    // parcial actualiza solo su fuente y conserva el último
    // valor verificado de las demás. Y la foto solo se
    // RENUEVA si algo verificó ahora: con 0 verificadas no
    // se guarda ni se le mueve la hora (la hora de una foto
    // es la de su última verificación real).
    final fusion = fusionarFotoPorDecidir(_foto?.conteos, r);
    if (!fusion.verificadoAhora) return;
    await guardarFotoPorDecidir(fusion.conteos);
    if (!mounted || gen != _gen) return;
    setState(() => _foto =
        FotoRemotaPorDecidir(fusion.conteos, ahoraHabana()));
  }

  Future<void> _cargarLocalesExtra() async {
    // P-GES-90 (A-14): las tres lecturas locales corren EN
    // PARALELO y publican UNA sola vez al final, bajo
    // guarda de generación (antes: en secuencia, publicando
    // cada sección por separado — el dinero esperaba tras
    // las congelaciones y una carga vieja podía publicar
    // sobre una nueva).
    final gen = ++_genLocales;
    Future<({bool ok, int pendientes})> leerCongelaciones() async {
      try {
        return await (widget.cargarCongelaciones ??
            () async {
              final e =
                  await CongelacionesService.instance.leerEspejo();
              return (
                ok: e.ok,
                pendientes: e.datos.where((c) => c.esPendiente).length,
              );
            })();
      } catch (_) {
        return (ok: false, pendientes: 0);
      }
    }

    Future<({bool ok, List<Map<String, dynamic>> filas})>
        leerArqueos() async {
      try {
        final a =
            await (widget.cargarArqueos ?? entrenadoresConPendiente)();
        return (ok: true, filas: a);
      } catch (_) {
        return (ok: false, filas: const <Map<String, dynamic>>[]);
      }
    }

    // 1.32 (Fase 3 — Momento 4, 5º): las alertas de
    // catálogo salen del espejo LOCAL de suplementos
    // (sin red, como todo lo local de esta bandeja).
    // Si la lectura falla, la fila no se finge vacía:
    // se marca no-ok y la bandeja lo dice, como con
    // las congelaciones (error ≠ vacío).
    Future<({bool ok, int n})> leerCatalogo() async {
      try {
        final n = await (widget.cargarCatalogo ??
            () async => conteoAlertasCatalogo(
                await LocalDb.instance.allMirror('suplementos')))();
        return (ok: true, n: n);
      } catch (_) {
        return (ok: false, n: 0);
      }
    }

    final fCong = leerCongelaciones();
    final fArq = leerArqueos();
    final fCat = leerCatalogo();
    final cong = await fCong;
    final arq = await fArq;
    final cat = await fCat;
    if (!mounted || gen != _genLocales) return;
    setState(() {
      _congelacionesOk = cong.ok;
      if (cong.ok) _congelaciones = cong.pendientes;
      _arqueosOk = arq.ok;
      // P-GES-90 (A-04): si la recarga de arqueos FALLA, las
      // filas viejas se RETIRAN de la acción — jamás se
      // liquida dinero sobre una foto que no se pudo
      // refrescar (antes la fila seguía liquidable junto al
      // aviso de error).
      _arqueos = arq.ok ? arq.filas : const [];
      _catalogoOk = cat.ok;
      if (cat.ok) _alertasCatalogo = cat.n;
      _localesCargando = false;
    });
  }

  /// El valor EFECTIVO de una remota: el de ahora si
  /// verificó; si no, el de la foto (marcado); si no hay
  /// ninguno, null = «sin verificar».
  ({int? valor, bool deFoto}) _efectivo(
      int? ahora, int? foto) {
    if (ahora != null) return (valor: ahora, deFoto: false);
    if (foto != null) return (valor: foto, deFoto: true);
    return (valor: null, deFoto: false);
  }

  @override
  Widget build(BuildContext context) {
    final ahora = _remotasAhora;
    final foto = _foto?.conteos;
    final vVales = _efectivo(ahora?.vales, foto?.vales);
    final vPlus = _efectivo(ahora?.plus, foto?.plus);
    final vCom = _efectivo(ahora?.comunidad, foto?.comunidad);
    final efectivas = ConteosRemotosPorDecidir(
      vales: vVales.valor,
      plus: vPlus.valor,
      comunidad: vCom.valor,
    );
    // 1.39: rellenos y adelantos ya no suman aquí —
    // su conteo vive en el Buzón (decisión de Jc).
    final locales = widget.incidencias +
        (_congelacionesOk ? (_congelaciones ?? 0) : 0) +
        (_catalogoOk ? _alertasCatalogo : 0);
    final verificadasAhora = ahora?.todasVerificadas ?? false;
    final algunaSinVerificar = !verificadasAhora;
    final t = titularPorDecidir(
      locales: locales,
      remotasEfectivas: efectivas,
      remotasVerificadasAhora: verificadasAhora,
      // 1.39 (Argón M1-03e): los fallos locales y los
      // arqueos también hablan en el titular.
      // P-GES-90 (A-02/A-03): y las incidencias verificadas
      // y la PRIMERA carga local ya terminada — «Todo al
      // día» solo con TODAS las fuentes verificadas.
      localesOk: _congelacionesOk &&
          _catalogoOk &&
          _arqueosOk &&
          !_localesCargando,
      incidenciasVerificadas: !widget.incidenciasSinVerificar,
      // 20×20 T3 · S01-229 (lado titular): con la lectura
      // de arqueos fallida, su conteo no afirma cifra —
      // la lista vieja tampoco se pinta accionable
      // (ver filasDecidir).
      arqueos: _arqueosOk ? _arqueos.length : 0,
    );
    // 1.35 (M-3): cuántas remotas quedaron sin verificar
    // (ni ahora ni en la foto): su fila ya no se pinta;
    // la línea de la bandeja las nombra en conjunto. Y si
    // alguna fila SÍ pinta un valor de la foto, la línea
    // lo dice (la foto manda en su redacción).
    final sinVerificarRemotas = [vVales, vPlus, vCom]
        .where((v) => v.valor == null)
        .length;
    // 1.39 (Argón M1-09): la línea de «sin conexión» NO se
    // pinta mientras la primera verificación remota está
    // en curso (aún sin respuesta de ahora): en un
    // arranque normal con conexión parpadeaba en cada
    // frío junto al indicador de «verificando». Aterrizada
    // la verificación sin verificar, la línea vuelve.
    final sinVerificarParaLinea = algunaSinVerificar &&
        !(_verificandoRemotas && _remotasAhora == null);
    final hayValoresDeFoto = [vVales, vPlus, vCom]
        .any((v) => v.deFoto && (v.valor ?? 0) > 0);
    // 1.39 (Argón M1-03e): los arqueos suman al total de
    // decisiones, como en el titular (antes el total de la
    // bandeja y su titular podían discrepar: el titular ya
    // los cuenta vía titularPorDecidir).
    final totalPd = locales + _arqueos.length + efectivas.sumaVerificada;

    Widget fila({
      required IconData icono,
      required String titulo,
      required int? valor,
      bool deFoto = false,
      required VoidCallback onTap,
    }) {
      // 1.34 Campo 2 (B-2, regla de Jc 2026-11-14): una
      // fila con CERO verificado NO aparece — ni local ni
      // remota. El titular ya contaba solo lo accionable
      // (sumaVerificada trata el null como no-cero
      // verificable y el cero no suma): filas y cabecera
      // dicen ahora lo mismo.
      // 1.35 (M-3): el null («sin verificar») tampoco
      // pinta su fila ya: CUATRO filas altas diciendo lo
      // mismo eran media pantalla para una sola frase.
      // El estado no se disfraza de cero ni de vacío —
      // la Compuerta 1 sigue en pie: la bandeja lo dice
      // UNA vez en su línea «Bandejas sin verificar —
      // sin conexión» y el titular jamás afirma «Todo al
      // día» sin verificar. Las lecturas LOCALES fallidas
      // (congelaciones, catálogo) conservan su línea de
      // error propia, que es la que queda visible.
      if (valor == 0 || valor == null) {
        return const SizedBox.shrink();
      }
      return ListTile(
        dense: true,
        contentPadding: EdgeInsets.zero,
        // 1.33 (pasada de diseño, veredicto de Jc en campo):
        // el icono va DENTRO del chip de marca con tinte —
        // el mismo IconoModuloBadge.naranja de «Buscar
        // cliente» — en vez del glifo cobalto plano y sin
        // contenedor que se leía «MSDOS del 95». El cobalto
        // desaparece de la bandeja; el ámbar de «sin
        // verificar» se queda: significa alerta, no adorno.
        leading: IconoModuloBadge.naranja(icono),
        title: Text(titulo, style: AppTexto.cuerpo),
        // 1.35 (M-3): el guardián de arriba ya devolvió
        // shrink con valor null o 0 — aquí valor siempre
        // es un entero > 0 verificado (de ahora o de foto).
        // SL-5B G07-11: la cifra se asienta con
        // MontoAnimado, no salta en un Text crudo.
        trailing: MontoAnimado(
                valor: valor.toDouble(),
                formato: (v) =>
                    deFoto ? '${v.toInt()} · foto' : '${v.toInt()}',
                style: AppTexto.conTabulares(
                    AppTexto.subtitulo.copyWith(
                        fontWeight: FontWeight.w700)),
              ),
        onTap: onTap,
      );
    }

    // 1.37 (HOME-C2): indicador de verificación remota,
    // compartido por la cabecera (uso suelto) y las filas
    // (modo embebida).
    final indicadorVerificando = Padding(
      padding: const EdgeInsets.only(bottom: AppEspacio.xs),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(
            width: 12,
            height: 12,
            child: CircularProgressIndicator(
              strokeWidth: 2,
              color: AppColores.textoSecundario(context),
            ),
          ),
          const SizedBox(width: AppEspacio.xs),
          Text('Verificando bandejas…',
              style: AppTexto.metadato.copyWith(
                  color: AppColores.textoSecundario(context))),
        ],
      ),
    );

    // Campo 1.35 (2026-11-17): cabecera y filas se
    // arman como dos listas y las comparten la tarjeta
    // propia (uso suelto y tests) y el modo embebida
    // (la Zona 2 del Mostrador): mismas filas, dos
    // envoltorios.
    final cabeceraBandeja = <Widget>[
      Row(
        children: [
          // 1.33 (diseño): la cabecera de la tarjeta
          // lleva el mismo chip con tinte que las filas
          // (verde cuando todo está al día, marca en
          // cuanto algo espera decisión).
          if (t.todoAlDia)
            IconoModuloBadge.verde(Icons.check_circle_rounded)
          else
            IconoModuloBadge.naranja(Icons.inbox_rounded),
          const SizedBox(width: AppEspacio.sm),
          const Expanded(
            child: Text('Por Decidir', style: AppTexto.titulo),
          ),
        ],
      ),
      // 1.35 (M-3): fuera el subtítulo que repetía el
      // título («Por Decidir» / «Por decidir»): la
      // línea solo vive cuando dice algo que el
      // título no dice — el conteo de pendientes o el
      // «Todo al día» verificado.
      if (t.todoAlDia || totalPd > 0) ...[
        Text(t.titular, style: AppTexto.secundario),
        const SizedBox(height: AppEspacio.xs),
      ],
      // (1.36 H-B4 136-887) verificación remota en curso:
      // línea sutil, la foto local sigue pintada. Vive en
      // la cabecera: la comparten el uso suelto y el modo
      // embebida de la Zona 2.
      // 1.37 (HOME-C2): el indicador sale de la lista de la
      // cabecera a una variable compartida — en modo
      // embebida la cabecera no se pinta y el indicador se
      // perdía; ahora las filas embebidas lo llevan delante.
      if (_verificandoRemotas) indicadorVerificando,
    ];
    // 1.48 (F3B-36): las filas nacen en DOS bloques de la
    // MISMA foto de carga (este mismo build): «Para
    // decidir ahora» con las fuentes que suman al titular
    // y «Solo para revisar» con las informativas. Cada
    // bloque solo se pinta si no está vacío.
    final filasDecidir = <Widget>[
          // --- Arqueos (Momento 3A): liquidar sin salir ---
          // 1.39 (principal nueva, híbrido): los arqueos
          // ABREN la bandeja — es dinero en mano de los
          // entrenadores esperando la mano del dueño, con
          // su botón «Liquidar Arqueo» en la propia fila.
          // (Hasta la 1.38 cerraban la lista.)
          // 20×20 T3 · S01-228: el fallo de lectura de
          // arqueos se anuncia con icono y REINTENTO —
          // antes era una línea de metadato perdida
          // entre las filas.
          if (!_arqueosOk)
            Row(
              children: [
                Icon(Icons.cloud_off_rounded,
                    size: 18, color: AppColores.alertaTexto(context)),
                const SizedBox(width: AppEspacio.sm),
                const Expanded(
                  child: Text(
                    'Arqueos: no se pudo leer el pendiente de arqueo.',
                    style: AppTexto.metadato,
                  ),
                ),
                TextButton(
                  onPressed: () => _cargarLocalesExtra(),
                  child: const Text('Reintentar'),
                ),
              ],
            ),
          // F2G-27: TODOS los arqueos se pintan — el titular
          // cuenta _arqueos.length y un «+N más» sin destino
          // contaría decisiones inalcanzables.
          // 20×20 T3 · S01-229: solo con la lectura buena —
          // con _arqueosOk en false la lista sería vieja o
          // parcial y sus filas de liquidar NO deben ser
          // accionables junto al error.
          if (_arqueosOk)
          for (final e in _arqueos)
            ListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              // 1.33 (diseño): la fila de arqueo también va
              // en chip con tinte, pero ÁMBAR: aquí el color
              // significa «efectivo esperando» (alerta), no
              // es adorno — se conserva el significado y se
              // le da el contenedor de la familia.
              leading: const IconoModuloBadge(
                icono: Icons.account_balance_wallet_rounded,
                tinte: AppColores.alerta,
                iconoOscuro: AppColores.ambarTactico,
                iconoClaro: AppColores.ambarTierra,
              ),
              title: Text(
                  // 1.37 (HOME-D4 · E4): una sola voz para
                  // el total «por recoger» — la de la Zona 1
                  // con cifra primero; esta fila conserva su
                  // importe POR ENTRENADOR (su razón de ser)
                  // sin repetir la redacción del total.
                  'Efectivo de ${e['nombre'] ?? ''}',
                  // 1.32 (integración, RD-7): con nombres
                  // largos a 360 dp el título sin tope
                  // comprimía el botón «Liquidar Arqueo» o
                  // desalineaba la bandeja a 3 líneas.
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: AppTexto.cuerpo),
              // F2G-27: la fila entera es tocable (misma
              // acción que su botón, con su misma guarda).
              onTap: _liquidandoArqueo
                  ? null
                  : () => _liquidarRapido(e),
              subtitle: Text(
                // P-GES-90 (A-16) + 20×20 T3 · S01-227:
                // parseo defensivo con «no consta»
                // distinguible del cero (ver
                // subtituloArqueoPorDecidir).
                subtituloArqueoPorDecidir(e),
                style: AppTexto.conTabulares(AppTexto.secundario),
              ),
              trailing: FilledButton.tonal(
                // Pasada (Argón): trailing más compacto —
                // el título (2 líneas con elipsis) gana el
                // aire que el botón ancho le quitaba con
                // nombres compuestos a 360 dp.
                // 1.35 (UI-24): medido — con la densidad
                // compacta el botón tocaba 40 dp: la
                // densidad compacta descuenta 8 dp del
                // mínimo resuelto, así que ni el suelo de
                // 48 del tema ni un minimumSize explícito
                // mandan con ella puesta. Fuera la densidad
                // compacta y declarado el mínimo de la
                // casa; el relleno horizontal que protege
                // el título no se toca.
                // 1.37 (HOME-D2): tonal de verdad — el
                // estilo de la casa (secondaryContainer)
                // fundido con el relleno local que protege
                // el título; «Liquidar Arqueo» deja de
                // competir con «Cobrar».
                style: AppTema.estiloBotonTonal(context).merge(
                  FilledButton.styleFrom(
                    padding: const EdgeInsets.symmetric(
                        horizontal: AppEspacio.sm),
                    minimumSize: const Size(64, 48),
                  ),
                ),
                // P-GES-90 (A-05): mientras una hoja de
                // liquidación está abierta, TODOS los
                // botones de liquidar se deshabilitan.
                onPressed:
                    _liquidandoArqueo ? null : () => _liquidarRapido(e),
                child: const Text('Liquidar Arqueo'),
              ),
            ),
          // --- Prioridad del dueño (1.32, Fase 3 —
          // Momento 4 del plano): 1º incidencias y
          // conversiones, 2º Plus, 3º congelaciones,
          // 4º vales, 5º alertas de catálogo y comunidad
          // al final. 1.39: los arqueos ABREN la bandeja
          // (bloque anterior) y rellenos/adelantos ya no
          // son filas de aquí — viven solo en el Buzón.
          // Las locales pintan en el frame 1 y las
          // remotas con su foto/sello: el orden visual
          // no cambia esa compuerta (cada fila enseña
          // su estado).
          fila(
            icono: Icons.sync_problem_rounded,
            titulo: 'Incidencias de sincronización',
            valor: widget.incidencias,
            onTap: () => widget.onIr(const ListaIncidenciasScreen()),
          ),
          // 1.39 (Argón M1-03b): si Home no pudo leer las
          // incidencias, la cifra de la fila es la última
          // buena y la bandeja lo dice, como con las demás
          // lecturas locales (error ≠ cero verificado).
          if (widget.incidenciasSinVerificar)
            const Text(
              'Incidencias: no se pudo leer el espejo local.',
              style: AppTexto.metadato,
            ),
          // F2G-27 (revisita C6 de la 1.42): el Plus SUMA al
          // titular (sumaVerificada/totalPd) — y lo que suma
          // tiene fila tocable o no suma. La fila vuelve,
          // apuntando a su pantalla; la tarjeta de Inicio
          // sigue existiendo como acceso de portada.
          fila(
            icono: Icons.smartphone_rounded,
            titulo: 'Reportes App Plus por confirmar',
            valor: vPlus.valor,
            deFoto: vPlus.deFoto,
            onTap: () => widget.onIr(const ReportesPlusScreen()),
          ),
          fila(
            icono: Icons.ac_unit_rounded,
            titulo: 'Congelaciones por decidir',
            valor: _congelacionesOk ? _congelaciones : null,
            onTap: () => widget.onIr(const CongelacionesScreen()),
          ),
          if (!_congelacionesOk)
            const Text(
              'Congelaciones: no se pudo leer el espejo local.',
              style: AppTexto.metadato,
            ),
          fila(
            icono: Icons.emoji_events_rounded,
            titulo: 'Vales de premio por aprobar',
            valor: vVales.valor,
            deFoto: vVales.deFoto,
            onTap: () => widget.onIr(const PremiosHubScreen()),
          ),
          // 1.48 (F3B-36): la fila de catálogo vive ahora
          // en el bloque «Solo para revisar» (filasRevisar).
          // 1.39: las filas de «Pomos por rellenar» y
          // «Adelantos por responder» SALEN de la bandeja
          // (decisión de Jc, 2026-11-22): viven solo en
          // el Buzón de la principal.
          fila(
            icono: Icons.groups_rounded,
            titulo: 'Reportes de Comunidad',
            valor: vCom.valor,
            deFoto: vCom.deFoto,
            onTap: () => widget.onIr(const ComunidadPanelScreen()),
          ),
    ];
    // 1.48 (F3B-36): el bloque informativo — las alertas
    // de catálogo, fuera del bloque de decisión.
    final filasRevisar = <Widget>[
          fila(
            icono: Icons.inventory_2_rounded,
            titulo: 'Alertas de catálogo (stock o precio)',
            valor: _catalogoOk ? _alertasCatalogo : null,
            onTap: () => widget.onIr(const SuplementosScreen()),
          ),
          if (!_catalogoOk)
            const Text(
              'Catálogo: no se pudo leer el espejo local.',
              style: AppTexto.metadato,
            ),
    ];
    // 1.48 (F3B-36): la composición final — titular del
    // bloque solo si el bloque pinta algo, y al pie la
    // línea de «sin verificar» de siempre, que no es de
    // ningún bloque: habla de la foto entera.
    final filasBandeja = <Widget>[
      if (bloqueDecidirVisiblePorDecidir(
        arqueos: _arqueos.length,
        arqueosOk: _arqueosOk,
        incidencias: widget.incidencias,
        incidenciasSinVerificar: widget.incidenciasSinVerificar,
        plus: vPlus.valor,
        congelaciones: _congelaciones,
        congelacionesOk: _congelacionesOk,
        vales: vVales.valor,
        comunidad: vCom.valor,
      )) ...[
        titularBloquePorDecidir('Para decidir ahora'),
        ...filasDecidir,
      ],
      if (bloqueRevisarVisiblePorDecidir(
        alertasCatalogo: _alertasCatalogo,
        catalogoOk: _catalogoOk,
      )) ...[
        titularBloquePorDecidir('Solo para revisar'),
        ...filasRevisar,
      ],
          if (sinVerificarParaLinea)
            // 1.33 (diseño): el aviso de «sin conexión» va
            // integrado en la tarjeta como línea con su
            // icono, no como texto suelto al pie: mismo
            // mensaje, mismo ámbar de alerta.
            Padding(
              padding: const EdgeInsets.only(top: AppEspacio.sm),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(Icons.cloud_off_rounded,
                      size: 14,
                      // P-GES-95: icono con el rol *Texto.
                      color: AppColores.alertaTexto(context)),
                  const SizedBox(width: AppEspacio.xs),
                  Expanded(
                    child: Text(
                      // 1.35 (M-3): la frase única de las
                      // bandejas sin verificar, con la
                      // redacción de la pieza. La foto solo
                      // se nombra cuando alguna fila pinta
                      // de verdad un valor suyo.
                      !hayValoresDeFoto
                          ? 'Bandejas sin verificar — sin conexión'
                          : sinVerificarRemotas > 0
                              ? 'Sin conexión: se enseña la última foto de '
                                  'las ${_foto!.hora.hour.toString().padLeft(2, '0')}:'
                                  '${_foto!.hora.minute.toString().padLeft(2, '0')} · '
                                  '$sinVerificarRemotas sin verificar.'
                              : 'Sin conexión: se enseña la última foto de '
                                  'las ${_foto!.hora.hour.toString().padLeft(2, '0')}:'
                                  '${_foto!.hora.minute.toString().padLeft(2, '0')}.',
                      style: AppTexto.metadato.copyWith(
                          color: AppColores.alertaTexto(context)),
                    ),
                  ),
                ],
              ),
            ),
    ];
    // Campo 1.35 (2026-11-17): «hay contenido» =
    // alguna fila visible (totalPd suma solo valores
    // verificados > 0), un arqueo por liquidar, una
    // lectura local fallida que decir o la línea de
    // «sin verificar». El «Todo al día» verificado y
    // en cero NO es contenido: en modo embebida la
    // bandeja desaparece, y la tarjeta de la Zona 2
    // con ella si tampoco hay atención (regla de Jc:
    // lo que está en cero no aparece).
    // 1.37 (HOME-C1): el fallo de lectura de ARQUEOS también
    // es contenido — sin él, si era el único problema, la
    // bandeja embebida desaparecía entera y su fila de error
    // (que sí está en filasBandeja) no se pintaba nunca en
    // el Mostrador: el error se disfrazaba de vacío, igual
    // que ya se evitaba con congelaciones y catálogo.
    final hayContenido = totalPd > 0 ||
        _arqueos.isNotEmpty ||
        !_arqueosOk ||
        !_congelacionesOk ||
        !_catalogoOk ||
        widget.incidenciasSinVerificar ||
        algunaSinVerificar;
    _reportarSiCambio(hayContenido, _contenidoReportado,
        (v) => _contenidoReportado = v, widget.alCambiarContenido);
    // E3-G: el total viaja al contenedor con la misma
    // disciplina post-frame que el «hay contenido».
    _reportarSiCambio(totalPd, _conteoReportado,
        (v) => _conteoReportado = v, widget.alCambiarConteo);
    // 1.41 (pieza 6): el total de ACCIÓN viaja por su
    // propio canal, con la misma disciplina: totalPd
    // sin las alertas de catálogo (que solo suman si
    // su lectura fue buena, como en locales).
    final conteoAccion =
        totalPd - (_catalogoOk ? _alertasCatalogo : 0);
    _reportarSiCambio(conteoAccion, _conteoAccionReportado,
        (v) => _conteoAccionReportado = v,
        widget.alCambiarConteoAccion);
    if (widget.embebida) {
      return hayContenido
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                  // 1.37 (HOME-C2): la embebida también
                  // dice que está verificando.
                  if (_verificandoRemotas) indicadorVerificando,
                  ...filasBandeja,
                ])
          : const SizedBox.shrink();
    }
    return Tarjeta(
      key: const ValueKey('por-decidir'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [...cabeceraBandeja, ...filasBandeja],
      ),
    );
  }

  Future<void> _liquidarRapido(Map<String, dynamic> e) async {
    // P-GES-90 (A-05): UNA sola hoja de liquidación a la vez.
    if (_liquidandoArqueo) return;
    // P-GES-90 (A-16): el id también se lee con parseo
    // defensivo (num o texto), sin cast sobre el mapa crudo.
    final tidCrudo = e['telegram_id'];
    final tid = tidCrudo is num
        ? tidCrudo.toInt()
        : int.tryParse('${tidCrudo ?? ''}');
    // (1.36 H-B4 136-886) sin Telegram no se liquida: se
    // DICE, no se vuelve en silencio. (La recarga al cerrar
    // la hoja ya es una sola: el final de esta función; la
    // de alDeshacer es del acto de deshacer, otro momento.)
    if (tid == null) {
      mostrarSnack(context,
          'Falta Telegram del entrenador: no se puede liquidar.',
          significado: SignificadoChip.alerta);
      return;
    }
    final nombre = '${e['nombre'] ?? ''}';
    final messenger = ScaffoldMessenger.of(context);
    setState(() => _liquidandoArqueo = true);
    ResultadoHojaArqueo? r;
    try {
      r = await mostrarHojaLiquidarArqueo(context,
          telegramId: tid, nombre: nombre);
    } finally {
      if (mounted) setState(() => _liquidandoArqueo = false);
    }
    if (r == null) return;
    if (r.modo == ModoHojaArqueo.entregaC1) {
      mostrarSnackEnMessenger(
        messenger,
        // 1.39 (Argón H-07): la moneda es la del
        // resultado — la pestaña C1 ya registra también
        // en USD y el aviso no puede decir CUP fijo.
        // 1.39 (Argón M1-09): el importe va con fmtMonto,
        // la voz de formato de la casa (miles con punto),
        // no con el toStringAsFixed que lo dejaba en
        // «9300» pelado.
        'Entrega anticipada registrada para $nombre '
        '(${fmtMonto(r.entregado)} ${r.moneda}).',
        significado: SignificadoChip.exito,
      );
    } else if (r.liquidacion == null) {
      // P-GES-90 (A-16): un resultado de cierre SIN
      // liquidación no puede reventar con `!` antes del
      // aviso y de la recarga: se avisa en llano y se sigue.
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
        alDeshacer: () async {
          await _cargarLocalesExtra();
          // 1.39 (Argón M1-02): deshacer también mueve el
          // dinero de la Zona 1 de Home.
          widget.alMutarArqueo?.call();
        },
      );
    }
    await _cargarLocalesExtra();
    // 1.39 (Argón M1-02): la liquidación cambió el «Por
    // recoger»: Home recarga su Zona 1 en el acto.
    widget.alMutarArqueo?.call();
  }
}
