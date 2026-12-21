/// Mi nómina (v1.12.0, Bloque 3 — Entrenadores B2–B5, C2, C3, C5,
/// F3, E3). Vista previa EN VIVO con NominaCalc (la misma definición
/// de «pagaron el mes» que la pantalla del dueño): nunca es el
/// cierre del mes, y el sello obligatorio lo dice en cabecera y en
/// el recibo exportable.
///
/// Offline: todo se lee de espejos locales; pedir un adelanto
/// encola la op (sube cuando haya red). Las solicitudes pendientes
/// NO entran en la matemática (solo los adelantos ya aprobados).
library;

import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../adelantos.dart';
import '../auth.dart';
import '../bloque3.dart';
import '../cliente_protegido.dart';
import '../localdb.dart';
import '../negocio.dart';
import '../nomina_bonos.dart';
import '../nomina_calc.dart';
import '../nomina_precalc.dart';
import '../perfil.dart';
import '../permisos_entrenador.dart';
import '../servicios.dart' as servicios_lib;
import '../sync.dart';
import '../tiempo.dart';
import 'app_bar.dart';
import 'componentes.dart';
import 'diseno.dart';
import 'historial_ventas.dart' show vendedorVentaSuplementoId;
import 'primitivas.dart';
import 'skeleton.dart';
import '../errores_sync.dart';
import '../app_log.dart';

/// 1.36 H-B3 (136-799): un bono con su signo — positivo
/// con '+', negativo con el '−' que ya trae fmtMonto (un
/// bono negativo es un descuento). Antes la vista previa
/// prefijaba '+' a fmtMonto y un bono de −500 se pintaba
/// «+-500». PURO.
String fmtBonoConSigno(double v) =>
    v > 0 ? '+${fmtMonto(v)}' : fmtMonto(v);

class MiNominaScreen extends StatefulWidget {
  /// 1.32 «Mostrador Táctico»: embebida = pestaña «Mi Nómina»
  /// del Pilar 4 (sin su AppBar).
  final bool embebida;

  /// 20×20 T2 · m041a-01: señal externa de refresco (el
  /// pilar la incrementa al VOLVER a la pestaña): la
  /// pestaña ya visitada recarga en vez de enseñar los
  /// importes de su primera visita — el refresco al
  /// volver solo estaba cableado para Caja.
  final ValueNotifier<int>? refresco;
  const MiNominaScreen({super.key, this.embebida = false, this.refresco});
  @override
  State<MiNominaScreen> createState() => _MiNominaScreenState();
}

class _MiNominaScreenState extends State<MiNominaScreen> {
  bool _cargando = true;
  // (136-802) triestado de carga con EstadoError y reintento.
  String? _errorCarga;
  String _pref = '';
  // 1.41 (G41): mes elegido en el selector ('' = el mes en
  // curso). Toda la carga ya colgaba del pref; solo
  // faltaba poder pedir otro mes.
  String _prefSel = '';

  /// Viendo un mes pasado: solo lectura (sin pedir
  /// adelanto ni avisos del presente).
  bool get _soloLectura =>
      _pref.isNotEmpty && _pref != NominaCalc.prefMesActual();
  int _clientesPagados = 0;
  int _tarifa = 150;

  /// 1.39 (Argón M5-10): los importes de la FOTO de
  /// liquidación del mes en curso, si el mes ya se liquidó.
  /// Con foto, la vista previa se compone de sus cifras
  /// congeladas — no del conteo vivo, que puede moverse
  /// tras la liquidación y contradecir el recibo ya pagado.
  ({
    double? base,
    double? tarifa,
    double bonos,
    double comisiones,
    double adelantos,
    double deudaEntrante,
    double? neto
  })? _impFotoMes;

  /// 1.41 (G41): el mes mostrado está liquidado (hay
  /// snapshot de liquidación, traiga o no importes): es la
  /// señal del sello «LIQUIDACIÓN CONGELADA». Las CIFRAS
  /// siguen mandando por _impFotoMes (regla N-5).
  bool _mesLiquidado = false;
  int _dosis = 0;
  double _comision = 0;
  // #1 (Argón nómina + decisión Jc): el entrenador SÍ ve sus
  // bonos en su resumen (antes el recibo decía "Sin bonos").
  double _bonosMes = 0;
  MesLibroAdelantos? _libro;
  // 1.37 (137-11): el bloque del libro falló en esta carga —
  // adelantos/deuda se enseñan como no leídos y el neto como
  // parcial, no como cifra buena.
  bool _libroFallo = false;
  // 1.39 G-A-30: la lectura de solicitudes falló en esta
  // carga (gemela de _libroFallo) — la sección lo dice en
  // vez de afirmar «Ninguna solicitud pendiente».
  bool _solicitudesFallo = false;
  // 1.50 (A2-23·C): el espejo se leyó pero las ops locales
  // vivas no: aviso visible con reintento, sin error total.
  bool _solicitudesPendientesNoLeidos = false;
  List<Map<String, dynamic>> _eventos = [];
  List<SolicitudAdelanto> _solicitudes = [];
  List<Map<String, dynamic>> _ventas = [];
  Map<int, String> _nombresClientes = {};
  // Cliente protegido (2026-10-26, Protegido 2 H7): ids de
  // clientes protegidos, para ocultar su nombre en _textoVenta.
  Set<int> _protegidos = {};
  double? _horasSinSubir;
  String _syncTexto = '';
  bool _pidiendo = false;
  // 1.50 (A9e-22): «Subir ahora» en vuelo — el botón se
  // deshabilita y lo dice mientras la sync forzada corre.
  bool _subiendo = false;
  // T22 (1.20): liquidaciones mías pendientes de confirmar
  // (cada una: mes + foto con desglose si ya bajó) y la
  // última confirmación hecha, para el acuse visible.
  String _miId = '';
  List<Map<String, dynamic>> _porConfirmar = [];
  Map<String, dynamic>? _ultimaConfirmada;
  // F2B-17: confirmaciones INDEPENDIENTES por mes (antes un
  // único _confirmando global bloqueaba todas las tarjetas).
  final Set<String> _confirmandoMeses = {};
  // P-GES-33 (GES-195 A-06/B-07): la lectura de mis
  // liquidaciones por confirmar falló en esta carga — se
  // dice, no se pinta como «no hay ninguna».
  bool _acusesFallo = false;
  // P-GES-33: la foto del mes no se pudo leer — no se sabe
  // si el mes está liquidado y la pantalla lo declara.
  bool _fotoMesFallo = false;
  // P-GES-33 (GES-195 A-07): ya hay una foto buena en
  // pantalla — las recargas la refrescan EN SITIO, sin
  // volver al esqueleto que sustituía todo el contenido.
  bool _hayDatos = false;
  // P-GES-33: cuántas filas de «Mis ventas» se enseñan
  // (la lista crece de 50 en 50 a demanda, no se corta en
  // silencio en las primeras 50).
  // 1.50 A9e-05 (CONSERVAR): NO se migra a slivers por
  // ahora — esta paginación de 50 en 50 y las ~2 tarjetas
  // de Nómina ya acotan el coste de las listas ansiosas.
  int _ventasVisibles = 50;
  Map<int, String> _nombresProductos = {};

  @override
  void initState() {
    super.initState();
    _cargar();
    // 20×20 T2 · m041a-01: recargar al oír la señal de
    // refresco del pilar (volver a la pestaña).
    widget.refresco?.addListener(_alRefrescoExterno);
  }

  @override
  void didUpdateWidget(covariant MiNominaScreen oldWidget) {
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
    // m041a-01 (cierre de la verificación del tramo):
    // la baja del listener vive AQUÍ, en el State que lo
    // registró — el commit original la dejó por error en
    // el dispose del diálogo de pedir adelanto, donde ni
    // el campo ni el handler existen y el árbol no
    // compilaba.
    widget.refresco?.removeListener(_alRefrescoExterno);
    super.dispose();
  }

  /// P-GES-33 (GES-195 A-05/A-06/B-07): la identidad se
  /// resuelve de UNA sola lectura de `usuarios_apk` por
  /// carga. Antes había CUATRO resolvedores (id, username,
  /// clave, tids) y cada uno releía y re-decodificaba la
  /// meta por su cuenta, con catch(_) devolviendo ''/null/{}:
  /// un fallo de lectura se pintaba como una nómina limpia
  /// en ceros. Ahora la lectura es una y su FALLO sube a
  /// _cargar, que pinta el error con reintento — la meta
  /// AUSENTE (null) sí es legítima y da identidad vacía.
  Future<List<Map<String, dynamic>>> _leerUsuariosApk() async {
    final raw = await LocalDb.instance.getMeta('usuarios_apk');
    if (raw == null || raw.isEmpty) return const [];
    final lista = jsonDecode(raw) as List;
    return [
      for (final u in lista) Map<String, dynamic>.from(u as Map),
    ];
  }

  /// Mi fila en la foto de usuarios (por telegram_id), o
  /// null si no estoy en ella.
  Map<String, dynamic>? _miFilaEn(List<Map<String, dynamic>> usuarios) {
    final tid = AuthService().telegramId;
    if (tid == null) return null;
    for (final m in usuarios) {
      if (LocalDb.normalizarTelegramId(m['telegram_id']) == tid) {
        return m;
      }
    }
    return null;
  }

  /// Mi clave de entrenador con el MISMO fallback que
  /// NominaScreen y nomina_total: clave del username y, si no
  /// resuelve, clave del nombre (N-4, 1.22: con solo el
  /// username, un entrenador cuyo username no contiene su
  /// nombre veía bonos 0 y deuda falsa en su libro).
  String? _claveDeFila(Map<String, dynamic>? fila) {
    if (fila == null) return null;
    return NominaCalc.claveEntrenador('${fila['username'] ?? ''}') ??
        NominaCalc.claveEntrenador('${fila['nombre'] ?? ''}');
  }

  /// Autoauditoría 1.22 #1: TODOS los telegram_id de usuarios_apk
  /// que resuelven a MI clave (el histórico y el actual si el
  /// entrenador cambió de cuenta): las comisiones por mes del
  /// libro deben sumar ambos, como hace el dueño con N-3.
  List<int> _tidsDeClave(
      List<Map<String, dynamic>> usuarios, String? clave) {
    if (clave == null) return const [];
    final out = <int>{};
    for (final m in usuarios) {
      final c = NominaCalc.claveEntrenador('${m['username'] ?? ''}') ??
          NominaCalc.claveEntrenador('${m['nombre'] ?? ''}');
      final t = LocalDb.normalizarTelegramId(m['telegram_id']);
      if (c == clave && t != null) out.add(t);
    }
    return out.toList();
  }

  /// Bonos por mes del entrenador actual (llave única), o mapa
  /// vacío si no se resuelve su identidad (sin identidad no se
  /// puede atribuir bono: no se inventa).
  Future<Map<String, double>> _bonosPorMes(
      String? clave, String desde, String hasta) async {
    if (clave == null) return const {};
    return BonosNominaService.instance.bonosPorMes(clave, desde, hasta);
  }

  // 1.36 H-B3 (136-798): token de generación de la carga
  // (el patrón de detalle/historial/control_acceso): dos
  // _cargar solapados aplicaban su setState en orden de
  // LLEGADA y la foto vieja podía pisar la nueva.
  int _genCarga = 0;

  Future<void> _cargar() async {
    final gen = ++_genCarga;
    // (Yunque R2-X1) red de seguridad: la bandera baja
    // SIEMPRE (y el fallo queda en bitácora), también si una lectura local lanza a mitad
    // (spinner eterno: la clase de la ficha 2026-11-02).
    try {
      await _cargarDatos(gen);
    } catch (e) {
      // El error NO se traga: queda en bitácora
      // (la clase nació de fallos mudos).
      AppLog.error('ui', 'carga_fallo', d: '$e');
      if (mounted && gen == _genCarga) {
        setState(() => _errorCarga = mensajeErrorAmable(e));
      }
    } finally {
      if (mounted && _cargando && gen == _genCarga) {
        setState(() => _cargando = false);
      }
    }
  }

  Future<void> _cargarDatos(int gen) async {
    // P-GES-33 (GES-195 A-07): el esqueleto solo nace en la
    // PRIMERA carga; con datos ya en pantalla, la recarga
    // conserva el modelo y lo refresca al llegar la foto
    // nueva (antes toda recarga sustituía la pantalla por
    // SkeletonNomina).
    if (!_hayDatos) setState(() => _cargando = true);
    // 1.41 (G41): el mes SELECCIONADO (o el en curso).
    final pref = _prefSel.isNotEmpty
        ? _prefSel
        : NominaCalc.prefMesActual();
    // #6 (Argón nómina): refrescar el pre-cálculo antes de
    // componer (igual que la pantalla del dueño).
    // 1.39 (Argón M5-02, BLOQUEANTE): por la vía SEGURA —
    // un fallo de lectura del conteo ya no se puentea a
    // «0 clientes»: sube y _cargar pinta el error con
    // reintento, como en la pantalla del dueño.
    final conteoSeguro =
        await NominaPrecalc.instance.asegurarSeguro(pref);
    if (conteoSeguro == null) {
      throw StateError(
          'No se pudo leer el conteo de clientes que pagaron '
          'el mes.');
    }
    final tid = AuthService().telegramId;
    final clientesPagados = conteoSeguro;
    // 1.49 (A9e-03): chequeos de generación ENTRE awaits
    // (antes solo al final): una carga superada abandona
    // sin seguir leyendo espejos ni componiendo.
    if (!mounted || gen != _genCarga) return;
    // 1.49 (A9e-01): la tarifa y la foto de usuarios_apk
    // son lecturas INDEPENDIENTES: en paralelo (antes la
    // carga las esperaba en fila, una tras otra).
    final (tarifa, usuariosApk) = await (
      PerfilService.instance.getPagoEntrenador(),
      _leerUsuariosApk(),
    ).wait;
    var dosis = 0;
    var comision = 0.0;
    List<Map<String, dynamic>> ventasServicio = [];
    // P-GES-33: la identidad sale de UNA lectura de
    // usuarios_apk (id, username, clave y tids de la misma
    // foto); si esa lectura FALLA, el error sube y la
    // pantalla lo pinta — no se compone una nómina de
    // ceros fingidos.
    final miFila = _miFilaEn(usuariosApk);
    final miClave = _claveDeFila(miFila);
    // Autoauditoría 1.22 #1: TODOS mis telegram_id (el
    // histórico y el actual si cambié de cuenta). Se
    // resuelven ANTES de la foto porque la comisión
    // titular también los necesita (D-B2-05, más abajo).
    final misTids =
        tid == null ? const <int>[] : _tidsDeClave(usuariosApk, miClave);
    if (tid != null) {
      // A9e-01: el espejo de ventas y las ops pendientes
      // de servicios tampoco dependen entre sí: en
      // paralelo (la fusión de abajo espera a ambas).
      final (espejo, ops) = await (
        LocalDb.instance.allMirror('servicio_ventas'),
        servicios_lib.opsPendientesServicios(),
      ).wait;
      // 1.29 (Oleada 2, D-B2-01): la foto suma espejo +
      // cola — las ventas que ESTE teléfono ya cobró y
      // aún no bajan al espejo entran en la comisión, y
      // los reversos pendientes cancelan su venta antes
      // de sumar (filasNominaDesdeCola, con deduplicación
      // por op_uuid). Sin esto la foto era solo-espejo y
      // una venta sin sincronizar no existía para la
      // nómina hasta que el sync la bajara.
      ventasServicio = [
        ...espejo,
        ...servicios_lib.filasNominaDesdeCola(
          ventasEspejo: espejo,
          ops: ops,
          tidSesion: tid,
        ),
      ];
      // 1.29 (Oleada 2, D-B2-05): la comisión del mes se
      // calcula con el conjunto COMPLETO de mis
      // telegram_id (histórico + actual), igual que el
      // libro de más abajo y que la pantalla del dueño
      // con N-3: con un solo tid, quien cambió de cuenta
      // de Telegram veía su comisión partida.
      final tidsFoto = misTids.isNotEmpty ? misTids : [tid];
      for (final t in tidsFoto) {
        final c = NominaCalc.comisionDosisDesdeVentas(
            ventasServicio, t, pref);
        dosis += c.dosis;
        comision += c.total;
      }
    }
    if (!mounted || gen != _genCarga) return;
    final miId = miFila == null ? '' : '${miFila['id'] ?? ''}';
    final miUser = miFila == null ? '' : '${miFila['username'] ?? ''}';
    final eventos = miId.isEmpty
        ? <Map<String, dynamic>>[]
        : await AdelantosService.instance
            .eventosDe(miId, telegramId: tid);
    MesLibroAdelantos? libro;
    // 1.37 (137-11, ADJ-09 M1-D1): si este bloque falla, el
    // neto NO se pinta como bueno: queda marcado parcial.
    var libroFallo = false;
    try {
      // Argón lote 4 BLOQUEANTE (cadena histórica rota): pasar solo
      // el mes actual convertía todos los adelantos viejos en deuda
      // entrante falsa y hundía el neto a 0. Igual que la pantalla
      // del dueño (ui/nomina.dart): cadena desde el primer mes con
      // eventos, con bruto y comisiones de CADA mes.
      var primero = pref;
      for (final ev in eventos) {
        final mm = '${ev['mes_nomina'] ?? ''}';
        // F-1 (1.50): solo un mes REAL siembra la cadena —
        // con «7 caracteres» entraban '2026-00'/'0001-01' y
        // el bucle de abajo colgaba Mi Nómina o lanzaba
        // miles de consultas.
        if (esMesIsoValido(mm) && mm.compareTo(primero) < 0) {
          primero = mm;
        }
      }
      final brutoPorMes = <String, double>{};
      final conteoPorMes = <String, int>{};
      var mesCadena = primero;
      // F-1: avance garantizado y cota dura — sin avance
      // o sobre la cota se lanza, y el catch de este
      // bloque marca el libro PARCIAL (libroFallo).
      var pasosCadena = 0;
      while (mesCadena.compareTo(pref) <= 0) {
        // 1.39 (Argón M5-02): también por la vía segura —
        // un conteo de la cadena ilegible marca el libro
        // como parcial (el catch de este bloque) en vez de
        // entrar como un 0 fingido en el bruto del mes.
        final n = await NominaCalc.clientesQuePagaronElMesSeguro(
            mesCadena);
        if (n == null) {
          throw StateError(
              'No se pudo leer el conteo de $mesCadena.');
        }
        conteoPorMes[mesCadena] = n;
        brutoPorMes[mesCadena] = n * tarifa.toDouble();
        // F-1: sin avance o sobre la cota, cortar (el
        // catch marca el libro parcial).
        final siguiente = avanceMesCadena(mesCadena);
        if (siguiente == null ||
            ++pasosCadena > kMaxMesesCadenaNomina) {
          throw StateError(
              'La cadena de meses no avanza en $mesCadena.');
        }
        mesCadena = siguiente;
      }
      // Terra lote-4 MEDIO (verificado NO-problema, se documenta):
      // con tid == null, miId es '' y eventos
      // es [] por construcción, y comision es 0 en esa rama; el
      // libro sale trivialmente en ceros, sin deuda falsa. Si
      // algún día la identidad dejara de exigir tid, esta rama
      // habría que revisarla: no se puede inventar comisión sin
      // identidad atribuible.
      // Autoauditoría 1.22 #1: por mes se suman TODOS mis tid
      // (histórico + actual), no solo el de la sesión.
      // (misTids se resolvió arriba, antes de la foto.)
      final comisionesPorMes = tid == null
          ? {pref: comision}
          : NominaCalc.comisionesPorMesDesdeVentasMulti(
              ventasServicio,
              misTids.isNotEmpty ? misTids : [tid],
              primero,
              pref);
      // #2 (Argón nómina): los bonos suman a la capacidad del
      // mes (misma regla que la pantalla del dueño).
      final bonosPorMes = await _bonosPorMes(miClave, primero, pref);
      // N-5 (1.22): los meses ya liquidados mandan por su foto,
      // no por la tarifa viva (ver aplicarFotosLibro).
      await AdelantosService.instance.aplicarFotosLibro(
        brutoPorMes: brutoPorMes,
        comisionesPorMes: comisionesPorMes,
        bonosPorMes: bonosPorMes,
        conteoPorMes: conteoPorMes,
        entrenadorId: miId,
        telegramId: tid,
      );
      final libros = libroAdelantos(
        eventos: eventos,
        brutoPorMes: brutoPorMes,
        comisionesPorMes: comisionesPorMes,
        bonosPorMes: bonosPorMes,
        hastaMes: pref,
      );
      for (final m in libros) {
        if (m.mes == pref) libro = m;
      }
    } catch (e) {
      // Antes: catch mudo — libro quedaba null, los getters
      // devolvían 0 y el neto se pintaba SIN descontar
      // adelantos ni deuda, sin ningún aviso.
      libroFallo = true;
      AppLog.error('ui', 'mi_nomina_libro_fallo', d: '$e');
    }
    List<SolicitudAdelanto> solicitudes = [];
    var solicitudesFallo = false;
    var solicitudesPendientesNoLeidos = false;
    try {
      solicitudes = await SolicitudesAdelantoService.instance.mias();
      // A2-23·C: la bandera del servicio tras mias().
      solicitudesPendientesNoLeidos = SolicitudesAdelantoService
          .instance.pendientesLocalesNoLeidos;
    } catch (e) {
      // 1.39 G-A-30: antes catch mudo — la lista quedaba
      // en [] y la UI afirmaba «Ninguna solicitud
      // pendiente» sobre una lectura rota (el bloque del
      // libro, justo arriba, sí declara su fallo: 137-11).
      solicitudesFallo = true;
      AppLog.error('ui', 'mi_nomina_solicitudes_fallo', d: '$e');
    }
    // C5: mis ventas (servicios por vendedor_id o registrado_por).
    // Yunque 1.34 (C2-2, decisión con la delegación de Jc): los
    // SUPLEMENTOS se unifican al mismo criterio — antes iban
    // solo por registrado_por y esta pantalla quedaba como la
    // excepción del arreglo C5: cuando un fiado lo salda OTRO,
    // el registrado_por pasa a ser el que salda y la venta del
    // vendedor original desaparecía de SU «Mis ventas» (el
    // caso exacto para el que nació vendedorVentaSuplementoId).
    // Manda el vendedor; el registrador es solo el respaldo
    // de las filas viejas sin vendedor. Sin atribución, la
    // fila no se muestra: no se inventa.
    final ventas = <Map<String, dynamic>>[];
    if (tid != null) {
      // P-GES-33 (GES-195 A-10/B-06): «Mis ventas» sale de
      // la MISMA lista que alimenta la comisión — espejo +
      // cola de servicios (ventasServicio, ya compuesta
      // arriba) y TODOS mis telegram_id, no solo el de la
      // sesión ni solo el espejo: una venta que cuenta en
      // la comisión se puede verificar en la lista.
      final tidsSet = (misTids.isNotEmpty ? misTids : [tid]).toSet();
      for (final v
          in await LocalDb.instance.allMirror('ventas_suplementos')) {
        final vend = vendedorVentaSuplementoId(v);
        if (vend != null && tidsSet.contains(vend)) {
          ventas.add({'origen': 'suplemento', ...v});
        }
      }
      for (final v in ventasServicio) {
        final vend = LocalDb.normalizarTelegramId(v['vendedor_id']) ??
            LocalDb.normalizarTelegramId(v['registrado_por']);
        if (vend != null && tidsSet.contains(vend)) {
          ventas.add({'origen': 'servicio', ...v});
        }
      }
      ventas.sort((a, b) =>
          '${b['fecha'] ?? b['creada_en'] ?? ''}'
              .compareTo('${a['fecha'] ?? a['creada_en'] ?? ''}'));
    }
    // P-GES-33 (GES-196 A-08): el nombre del producto de
    // cada suplemento, para que la fila de «Mis ventas» lo
    // nombre en vez de decir solo «suplemento».
    final nombresProductos = <int, String>{};
    for (final p in await LocalDb.instance.allMirror('suplementos')) {
      final id = (p['id'] as num?)?.toInt();
      if (id != null && '${p['nombre'] ?? ''}'.isNotEmpty) {
        nombresProductos[id] = '${p['nombre']}';
      }
    }
    final nombres = <int, String>{};
    final protegidos = <int>{};
    for (final c in await LocalDb.instance.allMirror('clientes')) {
      final id = (c['id'] as num?)?.toInt();
      if (id != null && '${c['nombre'] ?? ''}'.isNotEmpty) {
        nombres[id] = '${c['nombre']}';
        if (clienteEstaProtegido(c)) protegidos.add(id);
      }
    }
    double? horasSinSubir;
    try {
      final iso = await LocalDb.instance.isoOpPendienteMasAntigua();
      horasSinSubir = horasSinSubirDesde(iso, ahoraHabana());
    } catch (_) {}
    final syncTexto = await textoUltimaSyncNomina();
    // T22 (1.20): mis liquidaciones y su acuse. Una
    // liquidación es mía si su telegram_id es el mío o su
    // entrenador es mi id/usuario APK.
    var porConfirmar = <Map<String, dynamic>>[];
    Map<String, dynamic>? ultimaConfirmada;
    // P-GES-33 (GES-195 A-06): si esta lectura falla, la
    // pantalla lo DICE (antes el catch mudo lo pintaba
    // como «no hay liquidaciones por confirmar»).
    var acusesFallo = false;
    try {
      final svc = AdelantosService.instance;
      final liquidadas =
          await LocalDb.instance.allMirror('nomina_liquidada');
      final mias = liquidadas
          .where((l) =>
              (tid != null &&
                  LocalDb.normalizarTelegramId(
                          l['entrenador_telegram_id']) ==
                      tid) ||
              (miId.isNotEmpty && '${l['entrenador']}' == miId) ||
              (miUser.isNotEmpty &&
                  '${l['entrenador']}' == miUser))
          .toList()
        ..sort((a, b) => '${b['mes']}'.compareTo('${a['mes']}'));
      for (final l in mias) {
        final mesL = '${l['mes']}';
        if (mesL.length != 7) continue;
        final conf = await svc.confirmacionNomina(mesL,
            entrenadorId: miId, telegramId: tid);
        if (conf == null) {
          final snap = await svc.snapshotNomina(mesL,
              entrenadorId: miId, telegramId: tid);
          porConfirmar.add({'mes': mesL, 'snapshot': snap});
        } else if (ultimaConfirmada == null &&
            conf['confirmada_en'] != null &&
            // 1.50 (A9e-21): solo vale una fecha con su
            // prefijo ISO completo (el build recorta los
            // 10 primeros caracteres: un valor corto
            // lanzaba RangeError en cada reconstrucción).
            '${conf['confirmada_en']}'.length >= 10) {
          ultimaConfirmada = {
            'mes': mesL,
            'confirmada_en': conf['confirmada_en'],
          };
        }
      }
    } catch (e) {
      acusesFallo = true;
      AppLog.error('ui', 'mi_nomina_acuses_fallo', d: '$e');
    }
    // 1.39 (Argón M5-10): la foto de liquidación del mes en
    // curso, si existe: sus importes mandan en la vista
    // previa (ver _impFotoMes).
    ({
      double? base,
      double? tarifa,
      double bonos,
      double comisiones,
      double adelantos,
      double deudaEntrante,
      double? neto
    })? impFotoMes;
    var mesLiquidado = false;
    var fotoMesFallo = false;
    try {
      final snapMes = await AdelantosService.instance
          .snapshotNomina(pref, entrenadorId: miId, telegramId: tid);
      mesLiquidado = snapMes != null;
      impFotoMes =
          AdelantosService.importesDeFotoLiquidacion(snapMes);
    } catch (e) {
      // P-GES-33: sin esta lectura no se sabe si el mes ya
      // se liquidó: la pantalla lo declara en vez de pintar
      // la vista previa como si nada.
      fotoMesFallo = true;
      AppLog.error('ui', 'mi_nomina_foto_mes_fallo', d: '$e');
    }
    // 1.36 H-B3 (136-798): una carga superada no pinta.
    if (!mounted || gen != _genCarga) return;
    setState(() {
      _miId = miId;
      _impFotoMes = impFotoMes;
      _mesLiquidado = mesLiquidado;
      _porConfirmar = porConfirmar;
      _ultimaConfirmada = ultimaConfirmada;
      _acusesFallo = acusesFallo;
      _fotoMesFallo = fotoMesFallo;
      _nombresProductos = nombresProductos;
      _hayDatos = true;
      _pref = pref;
      _clientesPagados = clientesPagados;
      _tarifa = tarifa;
      _dosis = dosis;
      _comision = comision;
      _bonosMes = libro?.bonos ?? 0;
      _libro = libro;
      _libroFallo = libroFallo;
      _solicitudesFallo = solicitudesFallo;
      _solicitudesPendientesNoLeidos = solicitudesPendientesNoLeidos;
      _eventos = eventos;
      _solicitudes = solicitudes;
      _ventas = ventas;
      _nombresClientes = nombres;
      _protegidos = protegidos;
      _horasSinSubir = horasSinSubir;
      _syncTexto = syncTexto;
      _errorCarga = null;
      _cargando = false;
    });
  }

  // 1.39 (Argón M5-10): con foto de liquidación del mes,
  // base/comisión/neto salen de la foto, no del conteo vivo.
  double get _base =>
      _impFotoMes?.base ?? _clientesPagados * _tarifa.toDouble();
  double get _comisionVista => _impFotoMes?.comisiones ?? _comision;
  double get _adelantosMes => _libro?.adelantos ?? 0;
  double get _deudaEntrante => _libro?.deudaEntrante ?? 0;

  /// P-GES-33 (GES-195 A-01/B-01): el MODELO ÚNICO del mes
  /// para las LÍNEAS visibles — con foto de liquidación
  /// mandan SOLO sus campos (antes el neto salía de la foto
  /// pero las líneas de bonos/adelantos/deuda y la barra se
  /// componían del libro VIVO: las partidas podían no sumar
  /// el neto que la tarjeta anunciaba).
  double get _bonosVista => _impFotoMes?.bonos ?? _bonosMes;
  double get _adelantosVista =>
      _impFotoMes?.adelantos ?? _adelantosMes;
  double get _deudaVista => _impFotoMes?.deudaEntrante ?? _deudaEntrante;

  /// El libro falló Y no hay foto que lo supla: la línea
  /// es «—» (no leída), nunca un cero.
  bool get _libroNoLeido => _libroFallo && _impFotoMes == null;
  double get _neto {
    final imp = _impFotoMes;
    if (imp != null) {
      if (imp.neto != null) return imp.neto! < 0 ? 0 : imp.neto!;
      final n = (imp.base ?? _base) +
          imp.comisiones +
          imp.bonos -
          imp.adelantos -
          imp.deudaEntrante;
      return n < 0 ? 0 : n;
    }
    final n =
        _base + _comision + _bonosMes - _adelantosMes - _deudaEntrante;
    return n < 0 ? 0 : n;
  }

  /// #1 (Argón nómina): misma regla que NominaScreen (decisión Jc
  /// 2026-10-28) — sin can_ver_cifras no se muestra el conteo
  /// global; el entrenador ve solo su monto base.
  bool get _puedeVerConteo =>
      AuthService().isOwner || PermisosEntrenador().canVerCifras;

  /// N141-01-04 (Neon, MEDIO confirmado): hay CIFRAS
  /// congeladas que enseñar — el mes está liquidado Y la
  /// foto trae importes. La liquidación puede existir
  /// sin foto legible (filas legadas sin importes, el
  /// estado real en producción): entonces la tarjeta
  /// enseña cifras VIVAS y el sello «LIQUIDACIÓN
  /// CONGELADA» mentiría. Es el criterio de la 1.40,
  /// recuperado para el sello.
  bool get _cifrasCongeladas =>
      _mesLiquidado && _impFotoMes != null;

  /// N141-01-03 (Neon, ALTO confirmado): la tarifa
  /// CONGELADA en la foto de liquidación — la tupla de
  /// importes SÍ la trae (`tarifa_por_cliente`); la
  /// pantalla cargaba la viva y nunca usaba esta.
  int? get _tarifaFoto => _impFotoMes?.tarifa?.round();

  /// El conteo que la base de la foto implica (al
  /// liquidar, base = conteo × tarifa): sin él no se
  /// puede componer un desglose «N × tarifa» con cifras
  /// congeladas.
  int? get _conteoFoto {
    final imp = _impFotoMes;
    final b = imp?.base;
    final t = imp?.tarifa;
    if (b == null || t == null || t <= 0) return null;
    return (b / t).round();
  }

  String get _recibo => textoReciboNomina(
        pref: _pref,
        // N141-01-03 (misma familia): con foto de
        // liquidación, el recibo se compone con las
        // cifras CONGELADAS (base tal cual, y bonos /
        // adelantos / deuda de la foto), como la tarjeta:
        // con el conteo y la tarifa vivos, el texto que
        // el entrenador reenvía contradecía su propia
        // tarjeta del mes liquidado.
        clientesPagados: _conteoFoto ?? _clientesPagados,
        tarifa: _tarifaFoto ?? _tarifa,
        baseFoto: _impFotoMes?.base,
        dosis: _dosis,
        comision: _comisionVista,
        bonos: _impFotoMes?.bonos ?? _bonosMes,
        adelantosMes: _impFotoMes?.adelantos ?? _adelantosMes,
        deudaEntrante:
            _impFotoMes?.deudaEntrante ?? _deudaEntrante,
        mostrarConteo: _puedeVerConteo,
        sello: kSelloVistaPreviaNomina,
        syncTexto: _syncTexto,
        // Yunque 1.37 (B-01): el recibo hereda la marca de
        // parcial de la tarjeta — es el texto que se reenvía.
        libroFallo: _libroFallo,
        // P-GES-33 (GES-197 A-03/B-01): el neto del recibo
        // es EL de la pantalla (el resumen único), no un
        // recálculo propio que podía no coincidir con la
        // tarjeta que el entrenador está viendo.
        netoResumen: _neto,
      );

  Future<void> _copiarRecibo() async {
    await Clipboard.setData(ClipboardData(text: _recibo));
    if (!mounted) return;
    mostrarSnack(context, 'Recibo copiado al portapapeles.');
  }

  Future<void> _pedirAdelanto() async {
    // 1.29 (Oleada 4, barrido): el diálogo vive en un
    // StatefulWidget dueño de sus controladores
    // (_DialogoPedirAdelanto). Antes se disponían nada más
    // resolver el showDialog, con la animación de salida aún
    // reconstruyendo los campos (defecto D-B1-08).
    final r = await showDialog<({String monto, String motivo})>(
      context: context,
      builder: (_) => const _DialogoPedirAdelanto(),
    );
    if (r == null || !mounted) return;
    final montoTexto = r.monto;
    final motivoTexto = r.motivo;
    // La etiqueta pide pesos enteros: se parsea entero, no double.
    // Tope 100000 como guarda contra ceros de más (no es un límite
    // de negocio: un adelanto real no llega ahí).
    final monto = int.tryParse(montoTexto);
    if (monto == null || monto <= 0 || monto > 100000) {
      mostrarSnack(context, 'Escribe un monto entero mayor que 0 (máx. 100000).', significado: SignificadoChip.alerta);
      return;
    }
    setState(() => _pidiendo = true);
    try {
      // 20×20 T5 · M01-08: el servicio devuelve el
      // desenlace — una duplicada descartada se avisa como
      // tal, no como «solicitud guardada».
      final resultado = await SolicitudesAdelantoService.instance
          .pedir(monto: monto.toDouble(), motivo: motivoTexto);
      if (!mounted) return;
      if (resultado == ResultadoPedirAdelanto.duplicada) {
        mostrarSnack(context,
            'Ya tienes una solicitud idéntica esperando decisión: '
            'no se creó otra.',
            significado: SignificadoChip.alerta);
      } else {
        mostrarSnack(context, 'Solicitud guardada: sube al sincronizar y el dueño la decidirá.', significado: SignificadoChip.exito);
      }
      await _cargar();
    } catch (e) {
      if (!mounted) return;
      AppLog.error('mi_nomina', 'pedir_adelanto_fallo', d: '$e');
      mostrarSnack(context, 'No se pudo enviar: ${mensajeErrorAmable(e)}', significado: SignificadoChip.error);
    } finally {
      if (mounted) setState(() => _pidiendo = false);
    }
  }

  /// '2026-10' → 'octubre de 2026' (si no parsea, tal cual).
  String _etiquetaMes(String mes) {
    final m = int.tryParse(mes.length >= 7 ? mes.substring(5, 7) : '');
    if (m == null || m < 1 || m > 12) return mes;
    // 1.49 (A9e-08): nombre del mes desde la lista
    // compartida de tiempo.dart (nombreMesEs).
    return '${nombreMesEs(m)} de ${mes.substring(0, 4)}';
  }

  /// T22 (1.20): confirmar que recibí la nómina de un mes.
  Future<void> _confirmarRecepcion(Map<String, dynamic> item) async {
    if (_confirmandoMeses.contains('${item['mes']}')) return;
    // (136-776) la bandera se activa ANTES del diálogo (primer
    // await): con el setState tras el diálogo, un doble toque
    // abría dos confirmaciones de recepción de nómina.
    final mes = '${item['mes']}';
    _confirmandoMeses.add(mes);
    // P-GES-33 (GES-195 A-02/B-03): confirmar la recepción
    // exige el neto LEGIBLE de la foto — sin importe no se
    // confirma a ciegas, y el diálogo NOMBRA mes e importe.
    final imp = AdelantosService.importesDeFotoLiquidacion(
        item['snapshot'] as Map<String, dynamic>?);
    final neto = imp?.neto;
    if (neto == null) {
      _confirmandoMeses.remove(mes);
      if (mounted) {
        mostrarSnack(context,
            'Aún no llega el importe de esta nómina: no se '
            'puede confirmar a ciegas.',
            significado: SignificadoChip.alerta);
      }
      return;
    }
    try {
      final ok = await DialogoApp.confirmar(
        context,
        titulo: '¿Recibiste tu nómina?',
        mensaje: 'Confirmas que recibiste tu nómina de '
            '${_etiquetaMes(mes)}: ${fmtMonto(neto)} CUP. '
            'El dueño verá tu confirmación con la fecha y '
            'la hora.',
        aceptar: 'Sí, la recibí',
      );
      if (ok != true || !mounted) return;
      await AdelantosService.instance.confirmarRecepcionNomina(
        mes: mes,
        entrenadorId: _miId,
        entrenadorNombre: AuthService().displayName,
        entrenadorTelegramId: AuthService().telegramId,
      );
      if (!mounted) return;
      mostrarSnack(context, 'Recepción confirmada. ¡Gracias!',
          significado: SignificadoChip.exito);
      await _cargar();
    } catch (e) {
      if (!mounted) return;
      AppLog.error('mi_nomina', 'confirmar_recepcion_fallo', d: '$e');
      mostrarSnack(context, 'No se pudo confirmar: ${mensajeErrorAmable(e)}',
          significado: SignificadoChip.error);
    } finally {
      // P-GES-33 (GES-195 A-14): la bandera se libera
      // SIEMPRE en finally — también si el DIÁLOGO lanza
      // (antes solo la liberaba el camino feliz y la
      // acción quedaba bloqueada sin explicación).
      _confirmandoMeses.remove(mes);
      if (mounted) setState(() {});
    }
  }

  /// T22 (1.20): tarjeta de una liquidación pendiente de mi
  /// acuse, con el desglose de la foto (si ya bajó).
  Widget _tarjetaPorConfirmar(Map<String, dynamic> item) {
    final mes = '${item['mes']}';
    final snap = item['snapshot'] as Map<String, dynamic>?;
    // G-A-31 (1.39): la foto se lee con el lector ÚNICO
    // (AdelantosService.importesDeFotoLiquidacion, el de
    // Nómina y del cierre), que tolera importes como texto.
    // El cast duro local dejaba neto/base en null con la
    // foto ya en el teléfono y la tarjeta caía en «el
    // detalle aún no llega», invitando a confirmar la
    // recepción a ciegas. Foto sin base ni neto legibles =
    // null, como manda el lector (no se inventa la foto).
    final imp = AdelantosService.importesDeFotoLiquidacion(snap);
    final neto = imp?.neto;
    final base = imp?.base;
    final bonos = imp?.bonos;
    final comisiones = imp?.comisiones;
    final adelantos = imp?.adelantos;
    final deuda = imp?.deudaEntrante;
    return Padding(
      padding: const EdgeInsets.only(top: AppEspacio.md),
      child: Tarjeta(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(Icons.fact_check_rounded,
                    color: AppColores.naranja, size: 20),
                const SizedBox(width: AppEspacio.sm),
                Expanded(
                  child: Text(
                      'Nómina de ${_etiquetaMes(mes)} liquidada',
                      style: AppTexto.subtitulo),
                ),
              ],
            ),
            const SizedBox(height: AppEspacio.sm),
            if (snap == null)
              const Text(
                  'El dueño marcó tu nómina de este mes como '
                  'pagada. El detalle aún no llega a tu '
                  'teléfono; cuando llegue con el importe '
                  'podrás confirmar la recepción.',
                  style: AppTexto.cuerpo)
            else ...[
              // 20×20 T2 · S08-45: la Base en cero no se
              // pinta, como las líneas hermanas (>0).
              if (base != null && base != 0)
                Text('Base: ${fmtMonto(base)} CUP',
                    style: AppTexto.conTabulares(AppTexto.cuerpo)),
              if (bonos != null && bonos > 0)
                Text('Bonos: ${fmtMonto(bonos)} CUP',
                    style: AppTexto.conTabulares(AppTexto.cuerpo)),
              if (comisiones != null && comisiones > 0)
                Text('Comisión por dosis: '
                    '${fmtMonto(comisiones)} CUP',
                    style: AppTexto.conTabulares(AppTexto.cuerpo)),
              if (adelantos != null && adelantos > 0)
                Text('Adelantos: −${fmtMonto(adelantos)} CUP',
                    style: AppTexto.conTabulares(AppTexto.cuerpo)),
              // 1.39 (Argón M5-08): la foto con adelantos
              // NEGATIVOS (devolución) también se detalla.
              if (adelantos != null && adelantos < 0)
                Text(
                    'Devolución de adelanto: '
                    '+${fmtMonto(-adelantos)} CUP',
                    style: AppTexto.conTabulares(AppTexto.cuerpo)),
              if (deuda != null && deuda > 0)
                Text('Deuda del mes anterior: '
                    '−${fmtMonto(deuda)} CUP',
                    style: AppTexto.conTabulares(AppTexto.cuerpo)),
              if (neto != null)
                Padding(
                  padding:
                      const EdgeInsets.only(top: AppEspacio.xs),
                  child: Text('Neto recibido: '
                      '${fmtMonto(neto)} CUP',
                      style: AppTexto.subtitulo),
                ),
              // 1.36 H-B3 (136-803): foto parcial sin neto =
              // el detalle AÚN no llega completo — no se
              // pinta como una liquidación entera.
              if (neto == null)
                const Text(
                    'El detalle aún no llega completo a tu '
                    'teléfono; cuando llegue con el importe '
                    'podrás confirmar la recepción.',
                    style: AppTexto.cuerpo),
            ],
            const SizedBox(height: AppEspacio.md),
            // P-GES-33 (GES-195 B-03): el botón de confirmar
            // SOLO existe con neto legible — confirmar sin
            // saber cuánto se recibió no es un acuse, es un
            // acto de fe.
            if (neto != null)
              BotonPrimario(
                texto: 'Confirmar que la recibí',
                icono: Icons.check_rounded,
                cargando: _confirmandoMeses.contains(mes),
                onPressed: () => _confirmarRecepcion(item),
              )
            else
              const Text(
                'Aún no se puede confirmar: falta el importe '
                'de la liquidación.',
                style: AppTexto.secundario,
              ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    // 1.24 Bloque 3 (H-6): can_view_payroll también se cumple
    // aquí dentro, no solo ocultando el botón de Home (mismo
    // patrón que RankingServicios): cualquier otra ruta que
    // aterrice en esta pantalla encuentra el candado puesto.
    if (!AuthService().isOwner &&
        !PermisosEntrenador().canViewPayroll) {
      return Scaffold(
          appBar:
              widget.embebida ? null : appBarIron( 'Mi nómina'),
          body: const Center(
              child: Text('No tienes permiso para ver tu nómina.')));
    }
    return Scaffold(
      appBar: widget.embebida ? null : appBarIron( 'Mi nómina'),
      body: Column(
        children: [
          // UI136-02: sin SyncBanner propio — el estado de sync
          // se dice una sola vez, en el marco (Regla 6).
          Expanded(child: _cuerpo()),
        ],
      ),
    );
  }

  Widget _cuerpo() {
    if (_cargando) {
      // 1.36 H-B3 (136-803): el esqueleto de la casa (el
      // mismo SkeletonNomina de la cara del dueño), no un
      // spinner crudo.
      return const SkeletonNomina();
    }
    // (136-802) el fallo de carga no se pinta como nómina vacía.
    if (_errorCarga != null) {
      return EstadoError(
        titulo: 'No se pudo cargar tu nómina',
        detalle: _errorCarga,
        onReintentar: () {
          setState(() {
            _errorCarga = null;
            _cargando = true;
          });
          _cargar();
        },
      );
    }
    // 1.41 (G41): totales del mes para el subtítulo del
    // pliegue «Mis ventas».
    final tVentas = totalesVentasMesPorTipo(_ventas, _pref);
    return FadeEntrada(
      child: RefrescoIron(
        onRefresh: _cargar,
        child: ListView(
          padding: const EdgeInsets.all(AppEspacio.lg),
          children: [
            // 1.41 (G41, FR-10): selector de mes — el
            // entrenador también puede mirar sus meses
            // pasados (en solo lectura).
            SelectorMes(
              pref: _pref.isEmpty
                  ? NominaCalc.prefMesActual()
                  : _pref,
              prefMaximo: NominaCalc.prefMesActual(),
              onCambio: (nuevo) {
                // P-GES-33: al cambiar de mes, la lista de
                // ventas vuelve a su primera página.
                setState(() {
                  _prefSel = nuevo;
                  _ventasVisibles = 50;
                });
                _cargar();
              },
            ),
            const SizedBox(height: AppEspacio.md),
            // B3: sello obligatorio, en cabecera.
            // 1.41 (G41, FR-11): el sello es DINÁMICO — con
            // cifras congeladas dice que la cifra está
            // CONGELADA (verde); si no, la vista previa en
            // vivo de siempre. Antes la banda naranja era
            // permanente y la tarjeta repetía «Mes
            // liquidado…» en prosa: ahora el estado se dice
            // UNA vez, aquí.
            // N141-01-04: «congelada» exige foto CON
            // importes (_cifrasCongeladas), no solo la
            // liquidación — sin foto legible las cifras
            // son vivas y el sello de la vista previa es
            // el verdadero.
            // 1.38 (DES-NE-02): la línea de frescura de sync
            // sigue fuera — el estado de sincronización se
            // dice una sola vez por pantalla, en el marco.
            Align(
              alignment: Alignment.centerLeft,
              child: Container(
                padding: const EdgeInsets.symmetric(
                    horizontal: AppEspacio.md,
                    vertical: AppEspacio.sm),
                decoration: BoxDecoration(
                  color: (_cifrasCongeladas
                          ? AppColores.exito
                          : AppColores.naranja)
                      .withValues(alpha: 0.12),
                  borderRadius:
                      BorderRadius.circular(AppRadio.md),
                ),
                child: Text(
                  _cifrasCongeladas
                      ? 'LIQUIDACIÓN CONGELADA'
                      : kSelloVistaPreviaNomina,
                  style: AppTexto.cuerpo.copyWith(
                      fontWeight: FontWeight.w700,
                      color: _cifrasCongeladas
                          ? AppColores.exito
                          : null),
                ),
              ),
            ),
            // T22 (1.20): liquidaciones por confirmar y el
            // acuse de la última confirmada.
            // P-GES-33: si esa lectura falló, se dice — no
            // se pinta el silencio como «no hay ninguna».
            if (_acusesFallo)
              Padding(
                padding: const EdgeInsets.only(top: AppEspacio.md),
                child: Text(
                  'No se pudieron leer tus liquidaciones por '
                  'confirmar: baja para reintentar.',
                  style: AppTexto.secundario.copyWith(
                      color: AppColores.alertaTexto(context)),
                ),
              ),
            for (final item in _porConfirmar)
              _tarjetaPorConfirmar(item),
            if (_porConfirmar.isEmpty && _ultimaConfirmada != null)
              Padding(
                padding: const EdgeInsets.only(top: AppEspacio.md),
                child: Text(
                  '✓ Confirmaste tu nómina de '
                  '${_etiquetaMes('${_ultimaConfirmada!['mes']}')} '
                  // 1.50 (A9e-21): recorte con guarda de
                  // longitud (la misma del resto del
                  // archivo): un valor corto ya no lanza
                  // RangeError al pintar.
                  'el ${fmtFecha('${_ultimaConfirmada!['confirmada_en']}'.length >= 10 ? '${_ultimaConfirmada!['confirmada_en']}'.substring(0, 10) : '${_ultimaConfirmada!['confirmada_en']}')}.',
                  style: AppTexto.cuerpo
                      .copyWith(color: AppColores.exito),
                ),
              ),
            // E3: aviso de horas sin subir (no bloquea nada).
            // 1.36 H-B3 (136-803): el aviso trae su acción
            // («Subir ahora» aquí mismo, sin ir a la cola).
            // 1.41 (G41): solo en el mes en curso — es un
            // aviso del presente, no del mes que se mira.
            if (!_soloLectura &&
                _horasSinSubir != null &&
                _horasSinSubir! >= kHorasAvisoSinSubir)
              Container(
                margin: const EdgeInsets.only(top: AppEspacio.md),
                padding: const EdgeInsets.all(AppEspacio.md),
                decoration: BoxDecoration(
                  color: AppColores.alerta.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(AppRadio.md),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Icon(Icons.warning_amber_rounded,
                            size: 18,
                            color: AppColores.alertaTexto(context)),
                        const SizedBox(width: AppEspacio.sm),
                        Expanded(
                          child: Text(
                            'Llevas ${_horasSinSubir!.toStringAsFixed(0)} horas '
                            'sin subir operaciones.',
                            style: AppTexto.cuerpo.copyWith(
                                fontWeight: FontWeight.w600),
                          ),
                        ),
                      ],
                    ),
                    Align(
                      alignment: Alignment.centerRight,
                      child: TextButton(
                        // 1.50 (A9e-22): durante la subida el
                        // botón se deshabilita y lo dice — un
                        // toque por segundo ya no encadena
                        // syncs forzadas en paralelo.
                        onPressed: _subiendo
                            ? null
                            : () async {
                                setState(() => _subiendo = true);
                                try {
                                  // P-GES-33 (GES-195 A-14):
                                  // «Subir ahora» con guarda y
                                  // catch — un fallo del motor
                                  // ya no queda como un error
                                  // mudo sin explicación.
                                  try {
                                    await SyncEngine.instance
                                        .run(forzar: true);
                                  } catch (e) {
                                    AppLog.error('mi_nomina',
                                        'subir_ahora_fallo',
                                        d: '$e');
                                    if (!mounted) return;
                                    mostrarSnack(context,
                                        'No se pudo lanzar la '
                                        'sincronización: '
                                        '${mensajeErrorAmable(e)}',
                                        significado:
                                            SignificadoChip.error);
                                    return;
                                  }
                                  if (!mounted) return;
                                  mostrarSnack(context,
                                      'Sincronización lanzada: la cola sube lo pendiente.',
                                      significado:
                                          SignificadoChip.info);
                                  await _cargar();
                                } finally {
                                  if (mounted) {
                                    setState(
                                        () => _subiendo = false);
                                  }
                                }
                              },
                        child: Text(
                            _subiendo ? 'Subiendo…' : 'Subir ahora'),
                      ),
                    ),
                  ],
                ),
              ),
            const SizedBox(height: AppEspacio.md),
            // 1.25 T79: la vista previa (el neto) sube
            // ANTES de la explicación de la base:
            // primero mi dinero, luego el detalle.
            // B3: vista previa en vivo.
            Tarjeta(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Vista previa — ${_etiquetaMes(_pref)}',
                      style: AppTexto.subtitulo),
                  // 1.39 (Argón M5-10) → 1.41 (G41): con el
                  // mes liquidado las cifras son las de la
                  // foto — eso ya lo dice el sello dinámico
                  // de la cabecera («LIQUIDACIÓN
                  // CONGELADA»), una sola vez por pantalla;
                  // la línea en prosa que vivía aquí sale.
                  // P-GES-33 (GES-195 A-03): los dos casos en
                  // que el sello NO puede prometer la foto —
                  // liquidado sin foto legible (las cifras de
                  // abajo son el cálculo VIVO) y foto no
                  // comprobable (no se sabe si se liquidó).
                  if (_mesLiquidado && _impFotoMes == null) ...[
                    const SizedBox(height: AppEspacio.sm),
                    Text(
                      'Este mes ya se liquidó, pero la foto '
                      'de la liquidación aún no llega completa '
                      'a este teléfono: las cifras de abajo '
                      'son el cálculo vivo, no las congeladas.',
                      style: AppTexto.secundario.copyWith(
                          color: AppColores.alertaTexto(context)),
                    ),
                  ],
                  if (_fotoMesFallo) ...[
                    const SizedBox(height: AppEspacio.sm),
                    Text(
                      'No se pudo comprobar si este mes ya '
                      'está liquidado: las cifras de abajo '
                      'son el cálculo vivo.',
                      style: AppTexto.secundario.copyWith(
                          color: AppColores.alertaTexto(context)),
                    ),
                  ],
                  const SizedBox(height: AppEspacio.sm),
                  // 1.36 H-B3 (136-803): la vista previa
                  // lleva el sufijo CUP en sus importes,
                  // como el resto de la pantalla.
                  // 20×20 T2 · S08-49: la Base en cero no
                  // se pinta, como las líneas hermanas de
                  // abajo (DES-NE-01); el plegable «Cómo se
                  // calcula tu base» se queda: también
                  // explica un base 0.
                  if (_base != 0)
                    _linea('Base', '${fmtMonto(_base)} CUP'),
                  // 1.41 (G41, A4): «Cómo se calcula tu
                  // base» va PLEGADA tras la fila de la base,
                  // dentro de esta misma tarjeta (su tarjeta
                  // propia desaparece). El texto explicativo
                  // es el de siempre, sin tocar.
                  ExpansionTile(
                    tilePadding: EdgeInsets.zero,
                    childrenPadding: EdgeInsets.zero,
                    title: const Text('Cómo se calcula tu base',
                        style: AppTexto.cuerpo),
                    children: [
                      Align(
                        alignment: Alignment.centerLeft,
                        child: Text(
                          // #1 (Argón nómina): sin permiso
                          // de cifras, el conteo global no
                          // se muestra (solo el monto base
                          // propio).
                          // N141-01-03 (Neon, ALTO
                          // confirmado): con foto de
                          // liquidación, la explicación usa
                          // las cifras DE LA FOTO (su tarifa
                          // y el conteo que su base
                          // implica), como la fila «Base»
                          // de encima — con el conteo y la
                          // tarifa vivos, la explicación
                          // recalculaba a la tarifa de hoy
                          // el mes ya pagado a la antigua.
                          // Sin tarifa en la foto no hay
                          // desglose congelado que
                          // explicar: queda el monto.
                          _puedeVerConteo &&
                                  (_impFotoMes == null ||
                                      _conteoFoto != null)
                              ? textoBaseNominaExplicada(
                                  _conteoFoto ?? _clientesPagados,
                                  _tarifaFoto ?? _tarifa)
                              : 'Tu base este mes: '
                                  '${fmtMonto(_base)} CUP.',
                          style: AppTexto.cuerpo,
                        ),
                      ),
                    ],
                  ),
                  // B5 (1.23): las cifras hermanas llevan el
                  // MISMO semántico que en la cara del dueño
                  // (nomina.dart): a favor en exito (vía
                  // colorCifraNomina), lo que descuenta
                  // (adelantos y deuda) en error, y el neto en
                  // exito. En cero, neutro: el dueño ni siquiera
                  // pinta la línea. Es el mismo criterio que ya
                  // usaba la barra apilada de abajo (verde lo
                  // que cobra, rojo lo descontado).
                  // 1.38 (DES-NE-01): las líneas en CERO no se
                  // pintan (regla de Jc: filas en cero fuera) —
                  // la cara del dueño ya lo hace así en su
                  // tarjeta por entrenador (nomina.dart solo
                  // pinta bono/comisión/adelantos/deuda si son
                  // != 0); esta vista previa las pintaba las
                  // cuatro siempre, también en «0 CUP». Con el
                  // libro en fallo la línea NO es un cero: es
                  // un «—» que avisa, y se queda.
                  if (_comisionVista != 0)
                    _linea(
                        'Comisión dosis',
                        // Con foto no hay conteo de dosis
                        // congelado: solo el importe.
                        _impFotoMes != null
                            ? '${fmtMonto(_comisionVista)} CUP'
                            : '$_dosis dosis · ${fmtMonto(_comisionVista)} CUP',
                        color: colorCifraNomina(_comisionVista)),
                  // 1.36 H-B3 (136-799): Bonos con el
                  // formato CON SIGNO de la cara del dueño
                  // — el '+' fijo pintaba «+-500» con un
                  // bono negativo (descuento).
                  // 1.38 (ARGON-137 B3 + DES-NE-01, compuestos
                  // en la integración): con fallo del libro la
                  // línea se queda como «—» que avisa (B3: el 0
                  // por defecto no se pinta como cero real); sin
                  // fallo, la línea en cero no se pinta (NE-01).
                  // P-GES-33: las tres líneas salen del
                  // modelo único (las *_vista): con foto
                  // mandan sus campos; el «—» de no leído
                  // solo aplica si el libro falló Y no hay
                  // foto que lo supla.
                  if (_libroNoLeido || _bonosVista != 0)
                    _linea('Bonos',
                        _libroNoLeido
                            ? '—'
                            : '${fmtBonoConSigno(_bonosVista)} CUP',
                        color: _bonosVista != 0
                            ? colorCifraNomina(_bonosVista)
                            : null),
                  if (_libroNoLeido || _adelantosVista != 0)
                    _linea(
                        // 1.39 (Argón M5-08): adelantos
                        // NEGATIVO = devolución que suma: la
                        // línea lo nombra y lo pinta a favor
                        // (antes ni siquiera nacía).
                        _adelantosVista < 0
                            ? 'Devolución de adelanto'
                            : 'Adelantos del mes',
                        // 1.37 (137-11): sin lectura del libro
                        // no hay cero que enseñar: «—».
                        _libroNoLeido
                            ? '—'
                            : _adelantosVista < 0
                                ? '+${fmtMonto(-_adelantosVista)} CUP'
                                : '-${fmtMonto(_adelantosVista)} CUP',
                        color: _adelantosVista > 0
                            ? AppColores.error
                            : _adelantosVista < 0
                                ? AppColores.exito
                                : null),
                  if (_libroNoLeido || _deudaVista > 0)
                    _linea(
                        'Deuda arrastrada',
                        _libroNoLeido
                            ? '—'
                            : '-${fmtMonto(_deudaVista)} CUP',
                        color:
                            _deudaVista > 0 ? AppColores.error : null),
                  const Divider(),
                  // SL-5 G07-11: el NETO ESTIMADO se asienta
                  // contando hasta su cifra (MontoAnimado),
                  // no salta de golpe al recalcular.
                  Padding(
                    padding:
                        const EdgeInsets.symmetric(vertical: 2),
                    child: Row(
                      children: [
                        // UI136-16: el neto es LA cifra de
                        // esta tarjeta — sube a la jerarquía
                        // de la vista del dueño y de la
                        // precalculada (título + métrica), no
                        // una línea más en cuerpo.
                        const Expanded(
                          child: Text('NETO ESTIMADO',
                              style: AppTexto.titulo),
                        ),
                        MontoAnimado(
                          valor: _neto,
                          formato: (v) => fmtMonto(v),
                          style: AppTexto.metrica.copyWith(
                              color: colorCifraNomina(_neto)),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: AppEspacio.sm),
                  // 1.37 (137-11): el neto parcial se dice
                  // en la misma tarjeta que lo presenta.
                  // P-GES-33: con foto de liquidación el neto
                  // NO es parcial (manda la foto): el aviso
                  // solo nace sin foto que lo supla.
                  if (_libroNoLeido) ...[
                    Text(
                      '⚠ No se pudieron leer tus adelantos ni '
                      'tu deuda: este neto NO los descuenta.',
                      style: AppTexto.secundario.copyWith(
                          color: AppColores.alertaOscuro),
                    ),
                    const SizedBox(height: AppEspacio.sm),
                  ],
                  // N2 (estéticas 1.19): el neto como barra
                  // de composición. 1.25 T25: la pieza es
                  // compartida con la Nómina del dueño
                  // (BarraComposicionNomina).
                  // P-GES-33: la barra compone con las
                  // MISMAS vistas que las líneas y el neto
                  // (antes mezclaba foto en el neto y libro
                  // vivo en la barra).
                  BarraComposicionNomina(
                    bruto: _base + _comisionVista + _bonosVista,
                    neto: _neto,
                    descuentos: _adelantosVista + _deudaVista,
                  ),
                  const SizedBox(height: AppEspacio.sm),
                  const Text(
                    'El neto nunca baja de 0: si los adelantos '
                    'superan el bruto, el exceso queda como deuda '
                    'para el mes siguiente.',
                    style: AppTexto.secundario,
                  ),
                  const SizedBox(height: AppEspacio.md),
                  // 1.41 (G41, FR-12): el «Recibo» queda
                  // absorbido como botón al pie de esta
                  // tarjeta (su tarjeta propia desaparece);
                  // el texto del recibo NO cambia.
                  BotonSecundario(
                    texto: 'Copiar recibo',
                    icono: Icons.copy_rounded,
                    onPressed: _copiarRecibo,
                  ),
                ],
              ),
            ),
            const SizedBox(height: AppEspacio.md),
            // B4: mis adelantos + solicitudes (sin mezclar).
            Tarjeta(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('Mis adelantos',
                      style: AppTexto.subtitulo),
                  const SizedBox(height: AppEspacio.sm),
                  // P-GES-33 (GES-195 A-11/A-12/B-05): la
                  // sección es DEL MES que se mira — antes
                  // listaba toda la historia al mirar un mes
                  // pasado; y con el libro en fallo no afirma
                  // «sin adelantos» contra su propio aviso.
                  if (_eventos.isEmpty && _libroFallo)
                    const Text('No se pudieron leer tus adelantos.',
                        style: AppTexto.secundario)
                  else if (_eventos.isEmpty)
                    const Text('Sin adelantos registrados.',
                        style: AppTexto.secundario)
                  else if (_eventos
                      .where((e) =>
                          '${e['mes_nomina'] ?? ''}' == _pref)
                      .isEmpty)
                    Text(
                        'Sin adelantos en ${_etiquetaMes(_pref)}.',
                        style: AppTexto.secundario)
                  else
                    for (final e in _eventos.where(
                        (e) => '${e['mes_nomina'] ?? ''}' == _pref))
                      // 1.25 T79: el origen del adelanto va
                      // de CHIP, no pegado al texto.
                      _filaConChip(
                        '· ${fmtMonto((e['monto'] as num?)?.toDouble() ?? 0)} CUP'
                        ' · mes ${e['mes_nomina'] ?? ''}'
                        // Argón P3#8-parte-motivo: el servidor mete el
                        // motivo en la columna `nota`; `motivo` solo
                        // como respaldo.
                        '${(e['nota'] ?? e['motivo']) != null && '${e['nota'] ?? e['motivo']}'.isNotEmpty ? ' · ${e['nota'] ?? e['motivo']}' : ''}',
                        _origenAdelanto(e).isEmpty
                            ? null
                            : ChipEstado.semantico(
                                texto: _origenAdelanto(e)
                                    .replaceAll(' · ', ''),
                                significado:
                                    SignificadoChip.neutral),
                      ),
                  const SizedBox(height: AppEspacio.sm),
                  // 20×20 T2 · S08-52: el CTA «Pedir
                  // adelanto» sube AQUÍ, tras la lista de
                  // adelantos y ANTES del historial de
                  // solicitudes — al fondo de la tarjeta
                  // exigía hacer scroll por todas las
                  // resueltas y rechazadas para pedir.
                  // 1.41 (G41): en un mes pasado (solo
                  // lectura) no se pide adelanto: el pedido
                  // nace contra el presente.
                  if (!_soloLectura) ...[
                    const SizedBox(height: AppEspacio.xs),
                    BotonPrimario(
                      texto: 'Pedir adelanto',
                      icono: Icons.request_page_rounded,
                      // 1.36 H-B3 (136-803): el botón enseña
                      // el envío en curso (cargando), no solo
                      // se deshabilita en silencio.
                      cargando: _pidiendo,
                      onPressed: _pidiendo ? null : _pedirAdelanto,
                    ),
                    const SizedBox(height: AppEspacio.md),
                  ],
                  // 20×20 T5 · S08-56: las solicitudes NO
                  // llevan mes de nómina — al mirar un mes
                  // pasado se etiquetan como lo que son (la
                  // bandeja completa), no como si fueran del
                  // mes mirado (los adelantos de arriba sí
                  // van filtrados por _pref).
                  if (_soloLectura) ...[
                    Text(
                        'Las solicitudes no se filtran por mes: '
                        'esta es tu bandeja completa, no solo la '
                        'de ${_etiquetaMes(_pref)}.',
                        style: AppTexto.secundario),
                    const SizedBox(height: AppEspacio.sm),
                  ],
                  // 19/25: pedidos aún sin subir (op en cola): el
                  // entrenador los ve desde que los toca, no solo
                  // cuando bajan del servidor.
                  if (_solicitudes
                      .where((s) => s.estado == 'por_enviar')
                      .isNotEmpty) ...[
                    const Text('Por enviar (aún no sube al servidor)',
                        style: AppTexto.secundario),
                    for (final s in _solicitudes.where(
                        (s) => s.estado == 'por_enviar'))
                      // P-GES-33 (GES-196 B-04): la fila se
                      // toca y abre su detalle.
                      InkWell(
                        onTap: () => _detalleSolicitud(s),
                        child: _filaConChip(
                          '· ${_montoSolicitudTxt(s)} · ${s.motivo}'
                          '${s.creadoEn != null && s.creadoEn!.length >= 10 ? ' · ${s.creadoEn!.substring(0, 10)}' : ''}',
                          _chipSolicitud(s),
                        ),
                      ),
                    const SizedBox(height: AppEspacio.sm),
                  ],
                  const Text('Solicitudes pendientes (no descuentan)',
                      style: AppTexto.secundario),
                  // 1.50 (A2-23·C): espejo sí, ops locales
                  // no — se avisa con reintento sin pintar
                  // ausencia falsa ni error total.
                  if (_solicitudesPendientesNoLeidos &&
                      !_solicitudesFallo) ...[
                    Row(children: [
                      const Expanded(
                          child: Text(
                              'Pendientes locales no leídos: lo '
                              'que aún no ha subido puede no '
                              'verse aquí.',
                              style: AppTexto.secundario)),
                      TextButton(
                          onPressed: () => _cargar(),
                          child: const Text('Reintentar')),
                    ]),
                  ],
                  // 1.39 G-A-30: con la lectura fallida se
                  // dice eso, no «ninguna pendiente».
                  if (_solicitudesFallo)
                    const Text('No se pudieron leer tus solicitudes.',
                        style: AppTexto.secundario)
                  else if (_solicitudes
                      .where((s) => s.pendiente)
                      .isEmpty)
                    const Text('Ninguna solicitud pendiente.',
                        style: AppTexto.secundario)
                  else
                    for (final s in _solicitudes.where((s) => s.pendiente))
                      InkWell(
                        onTap: () => _detalleSolicitud(s),
                        child: _filaConChip(
                          '· ${_montoSolicitudTxt(s)} · ${s.motivo}'
                          // 1.36 H-B3 (136-800): la MISMA
                          // guarda length >= 10 de «Por
                          // enviar» — un creadoEn corto
                          // lanzaba al construir la lista.
                          '${s.creadoEn != null && s.creadoEn!.length >= 10 ? ' · ${s.creadoEn!.substring(0, 10)}' : ''}',
                          _chipSolicitud(s),
                        ),
                      ),
                  // 20×20 T2 · S08-52: el HISTORIAL de
                  // solicitudes (resueltas y no aceptadas)
                  // va PLEGADO en un ExpansionTile — es
                  // consulta ocasional, no el trabajo del
                  // día; las pendientes y las por-enviar
                  // siguen a la vista arriba, sin pliegue.
                  if (_solicitudes.any((s) =>
                      (!s.pendiente &&
                          s.estado != 'por_enviar' &&
                          s.estado != 'rechazada') ||
                      s.estado == 'rechazada'))
                    ExpansionTile(
                      tilePadding: EdgeInsets.zero,
                      childrenPadding: EdgeInsets.zero,
                      title: const Text('Historial de solicitudes',
                          style: AppTexto.secundario),
                      children: [
                        // v1.12.0 (F3 destino): solicitudes resueltas con
                        // su destino, cuando el dato llega del espejo.
                        // P-GES-33 (GES-196 A-03/B-03): «rechazada»
                        // (el servidor no aceptó el PEDIDO) NO es
                        // una resuelta del dueño: sale de esta
                        // lista y tiene su propio bloque debajo.
                        if (_solicitudes
                            .where((s) =>
                                !s.pendiente &&
                                s.estado != 'por_enviar' &&
                                s.estado != 'rechazada')
                            .isNotEmpty) ...[
                          const Text('Solicitudes resueltas',
                              style: AppTexto.secundario),
                          for (final s in _solicitudes.where((s) =>
                              !s.pendiente &&
                              s.estado != 'por_enviar' &&
                              s.estado != 'rechazada'))
                            InkWell(
                              onTap: () => _detalleSolicitud(s),
                              child: _filaConChip(
                                '· ${_montoSolicitudTxt(s)} · ${s.motivo}'
                                '${s.destinoEtiqueta != null ? ' · destino: ${s.destinoEtiqueta}' : ''}'
                                '${s.estado == 'rechazado' && (s.motivoResolucion ?? '').isNotEmpty ? ' · «${s.motivoResolucion}»' : ''}',
                                _chipSolicitud(s),
                              ),
                            ),
                        ],
                        // 1.39 (Argón M6-02) → P-GES-33: el pedido
                        // que el servidor no aceptó al subirlo se
                        // enseña con su motivo en su propio bloque
                        // — antes desaparecía de «mías» en silencio
                        // o se colaba entre las resueltas.
                        if (_solicitudes
                            .where((s) => s.estado == 'rechazada')
                            .isNotEmpty) ...[
                          const SizedBox(height: AppEspacio.sm),
                          const Text('No aceptadas por el servidor',
                              style: AppTexto.secundario),
                          for (final s in _solicitudes
                              .where((s) => s.estado == 'rechazada'))
                            InkWell(
                              onTap: () => _detalleSolicitud(s),
                              child: _filaConChip(
                                '· ${_montoSolicitudTxt(s)} · ${s.motivo}'
                                ' · el servidor no lo aceptó'
                                '${(s.motivoResolucion ?? '').isNotEmpty ? ': ${s.motivoResolucion}' : ''}',
                                _chipSolicitud(s),
                              ),
                            ),
                        ],
                      ],
                    ),
                  // (S08-52: el botón «Pedir adelanto» ya
                  // no vive aquí — subió sobre el historial.)
                ],
              ),
            ),
            const SizedBox(height: AppEspacio.md),
            // C5: historial de mis ventas.
            // 1.41 (G41, FR-12): «Mis ventas» se pliega —
            // su resumen (total del mes + comisión) vive
            // en el subtítulo del pliegue y el detalle se
            // abre a demanda.
            Tarjeta(
              padding: EdgeInsets.zero,
              child: ExpansionTile(
                tilePadding: const EdgeInsets.symmetric(
                    horizontal: AppEspacio.lg),
                childrenPadding: const EdgeInsets.fromLTRB(
                    AppEspacio.lg, 0, AppEspacio.lg, AppEspacio.lg),
                title: const Text('Mis ventas',
                    style: AppTexto.subtitulo),
                subtitle: Text(
                  // P-GES-33 (GES-196 A-04): el subtítulo
                  // distingue el vacío real de una cifra —
                  // antes pintaba «0 CUP · comisión 0» igual
                  // para sin ventas que para ventas en cero.
                  _ventas.isEmpty
                      ? 'Sin ventas registradas en '
                          '${_etiquetaMes(_pref)}'
                      : '${fmtMonto(tVentas.dosis + tVentas.suplementos)} '
                          'CUP en ventas · comisión '
                          '${fmtMonto(_comisionVista)} CUP',
                  style: AppTexto.secundario,
                ),
                children: [
                  // La Column interior conserva la
                  // alineación a la izquierda del contenido
                  // tal como vivía en la tarjeta plana.
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                  // 1.25 T79: el total del mes por tipo en
                  // tarjetas, antes de la lista — cuánto
                  // vendí de cada cosa sin sumar de cabeza.
                  if (_ventas.isNotEmpty) ...[
                    Builder(builder: (context) {
                      final t = totalesVentasMesPorTipo(
                          _ventas, _pref);
                      Widget mini(String titulo, double total,
                          int n, IconData icono) {
                        return Expanded(
                          child: Container(
                            padding: const EdgeInsets.all(
                                AppEspacio.md),
                            decoration: BoxDecoration(
                              color: AppColores.naranja
                                  .withValues(alpha: 0.08),
                              borderRadius: BorderRadius.circular(
                                  AppRadio.md),
                            ),
                            child: Column(
                              crossAxisAlignment:
                                  CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    Icon(icono,
                                        size: 16,
                                        color:
                                            AppColores.naranja),
                                    const SizedBox(
                                        width: AppEspacio.xs),
                                    Text(titulo,
                                        style:
                                            AppTexto.etiqueta),
                                  ],
                                ),
                                const SizedBox(
                                    height: AppEspacio.xs),
                                Text('${fmtMonto(total)} CUP',
                                    style: AppTexto.titulo),
                                Text(
                                    // P-GES-33 (GES-196 A-09):
                                    // el periodo se NOMBRA —
                                    // «este mes» también al
                                    // mirar un mes pasado.
                                    '$n venta${n == 1 ? '' : 's'} en '
                                    '${_etiquetaMes(_pref)}',
                                    style:
                                        AppTexto.secundario),
                              ],
                            ),
                          ),
                        );
                      }

                      return Column(
                        crossAxisAlignment:
                            CrossAxisAlignment.start,
                        children: [
                          Row(
                            crossAxisAlignment:
                                CrossAxisAlignment.start,
                            children: [
                              mini('Dosis', t.dosis, t.nDosis,
                                  Icons.local_drink_rounded),
                              const SizedBox(width: AppEspacio.sm),
                              mini('Suplementos', t.suplementos,
                                  t.nSuplementos,
                                  Icons.medication_rounded),
                            ],
                          ),
                          // P-GES-33 (GES-196 A-01/B-01): las
                          // ventas en USD se CUENTAN como
                          // filas con su moneda, fuera de los
                          // totales CUP (decisión C-1) — ya
                          // no desaparecen de todo conteo.
                          if (t.nUsd > 0) ...[
                            const SizedBox(height: AppEspacio.sm),
                            Text(
                              'Además: ${t.nUsd} '
                              'venta${t.nUsd == 1 ? '' : 's'} en '
                              'USD por ${fmtMonto(t.usd)} USD '
                              '(no suman en los totales CUP).',
                              style: AppTexto.secundario,
                            ),
                          ],
                          // P-GES-33 (GES-197 A-12/B-03): la
                          // bolsa de filas sin monto o sin
                          // fecha se VE — antes se excluían
                          // de los totales en silencio.
                          if (t.nSinMonto + t.nSinFecha > 0) ...[
                            const SizedBox(height: AppEspacio.sm),
                            Text(
                              '${t.nSinMonto + t.nSinFecha} '
                              'fila${t.nSinMonto + t.nSinFecha == 1 ? '' : 's'} '
                              'sin monto o sin fecha no '
                              'entra${t.nSinMonto + t.nSinFecha == 1 ? '' : 'n'} '
                              'en estos totales.',
                              style: AppTexto.secundario,
                            ),
                          ],
                        ],
                      );
                    }),
                    const SizedBox(height: AppEspacio.md),
                  ],
                  if (_ventas.isEmpty)
                    const Text(
                      'Sin ventas registradas a tu nombre en este '
                      'teléfono.',
                      style: AppTexto.secundario,
                    )
                  else ...[
                    // 1.36 H-B3 (136-803): la lista se corta
                    // en 50 y lo DICE («50 de N»).
                    // P-GES-33 (GES-196 A-07/B-05): y se
                    // puede SEGUIR — «Mostrar 50 más» abre
                    // el resto sin salir de la pantalla.
                    if (_ventas.length > _ventasVisibles)
                      Padding(
                        padding: const EdgeInsets.only(
                            bottom: AppEspacio.sm),
                        child: Text(
                          'Mostrando $_ventasVisibles de '
                          '${_ventas.length} ventas',
                          style: AppTexto.secundario,
                        ),
                      ),
                    for (final v in _ventas.take(_ventasVisibles))
                      Text(
                        _textoVenta(v),
                        style: AppTexto.cuerpo,
                      ),
                    if (_ventas.length > _ventasVisibles)
                      Align(
                        alignment: Alignment.centerLeft,
                        child: TextButton(
                          onPressed: () => setState(
                              () => _ventasVisibles += 50),
                          child: const Text('Mostrar 50 más'),
                        ),
                      ),
                  ],
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// 1.25 T79: una línea de adelanto/solicitud con su
  /// chip de estado a la derecha, como en la nómina del
  /// dueño (el estado no va escondido en el texto).
  Widget _filaConChip(String texto, Widget? chip) {
    if (chip == null) return Text(texto, style: AppTexto.cuerpo);
    return Padding(
      padding: const EdgeInsets.only(bottom: AppEspacio.xs),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(child: Text(texto, style: AppTexto.cuerpo)),
          const SizedBox(width: AppEspacio.sm),
          chip,
        ],
      ),
    );
  }

  /// P-GES-33 (GES-196 A-03/B-03): la taxonomía CERRADA de
  /// estados de una solicitud — la palabra de cada estado
  /// conocido y, para cualquiera que no esté en el
  /// catálogo, «Estado por revisar» (antes el default era
  /// «Pendiente»: un estado desconocido se pintaba como un
  /// pendiente normal). La consumen el chip y el detalle.
  String _etiquetaSolicitud(SolicitudAdelanto s) => switch (s.estado) {
        'por_enviar' => 'Por enviar',
        'pendiente' => 'Pendiente',
        'aprobado' => 'Aprobada',
        'rechazado' => 'Rechazada',
        // 1.39 (Argón M6-02): 'rechazada' no es la decisión
        // del dueño: es el servidor no aceptando el PEDIDO.
        'rechazada' => 'No aceptada',
        _ => 'Estado por revisar',
      };

  /// 1.25 T79: el chip de una solicitud según su estado.
  /// 20×20 T5 · M01-07: el importe de una solicitud solo
  /// se pinta si se leyó de verdad — un monto ilegible no
  /// se presenta como «0 CUP».
  String _montoSolicitudTxt(SolicitudAdelanto s) =>
      s.montoLegible ? '${fmtMonto(s.monto)} CUP' : 'importe sin leer';

  Widget _chipSolicitud(SolicitudAdelanto s) {
    return switch (s.estado) {
      'por_enviar' => ChipEstado.semantico(
          texto: _etiquetaSolicitud(s),
          significado: SignificadoChip.alerta),
      'aprobado' => ChipEstado.semantico(
          texto: _etiquetaSolicitud(s),
          significado: SignificadoChip.exito),
      'rechazado' || 'rechazada' => ChipEstado.semantico(
          texto: _etiquetaSolicitud(s),
          significado: SignificadoChip.error),
      'pendiente' => ChipEstado.semantico(
          texto: _etiquetaSolicitud(s),
          significado: SignificadoChip.alerta),
      _ => ChipEstado.semantico(
          texto: _etiquetaSolicitud(s),
          significado: SignificadoChip.alerta),
    };
  }

  /// P-GES-33 (GES-196 B-04): el detalle de una solicitud
  /// al tocar su fila — importe, motivo, estado con su
  /// palabra de la taxonomía, fechas y la resolución si la
  /// hay (la fila de una línea no podía abrir el porqué).
  Future<void> _detalleSolicitud(SolicitudAdelanto s) async {
    await showDialog<void>(
      context: context,
      builder: (ctx) => DialogoApp(
        titulo: 'Solicitud de adelanto',
        iconoTitulo: Icons.request_page_rounded,
        contenido: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Importe: ${_montoSolicitudTxt(s)}',
                style: AppTexto.subtitulo),
            const SizedBox(height: AppEspacio.sm),
            Text('Motivo: ${s.motivo}'),
            Text('Estado: ${_etiquetaSolicitud(s)}'),
            if (s.creadoEn != null && s.creadoEn!.length >= 10)
              Text('Pedida el ${fmtFecha(s.creadoEn!.substring(0, 10))}'),
            if (s.destinoEtiqueta != null)
              Text('Destino: ${s.destinoEtiqueta}'),
            if ((s.motivoResolucion ?? '').isNotEmpty)
              Text('Resolución: ${s.motivoResolucion}'),
          ],
        ),
        acciones: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Cerrar'),
          ),
        ],
      ),
    );
  }

  /// Origen del adelanto en palabras claras, solo cuando el
  /// espejo lo trae (filas viejas no lo tienen: no se inventa).
  String _origenAdelanto(Map<String, dynamic> e) {
    return switch ('${e['origen'] ?? ''}') {
      'fondo_dueno' => ' · nómina',
      'caja_turno' => ' · pendiente a entregar',
      _ => '',
    };
  }

  String _textoVenta(Map<String, dynamic> v) {    final fecha = '${v['fecha'] ?? v['creada_en'] ?? ''}';
    final fechaCorta = fecha.length >= 10 ? fecha.substring(0, 10) : fecha;
    final cid = (v['cliente_id'] as num?)?.toInt();
    // Cliente protegido (2026-10-26, Protegido 2 H7): el nombre se
    // oculta, pero el monto se queda para cuadrar la comisión.
    final cliente = cid != null && _protegidos.contains(cid)
        ? 'Cliente protegido 🔒'
        : (cid != null
            ? (_nombresClientes[cid] ?? 'Cliente #$cid')
            // N-10 (1.22): sin cliente_id no hay cruce posible
            // con protegidos: el nombre crudo solo lo ve el
            // dueño; el entrenador ve el genérico.
            : (AuthService().isOwner
                ? ('${v['cliente_nombre'] ?? ''}')
                : 'Cliente'));
    // P-GES-33 (GES-196 A-08): el suplemento se nombra por
    // su PRODUCTO cuando se puede resolver (antes la fila
    // decía solo «suplemento», sin qué se vendió).
    final prodId = (v['producto_id'] as num?)?.toInt();
    final nombreProd =
        prodId != null ? _nombresProductos[prodId] : null;
    final tipo = v['origen'] == 'suplemento'
        ? 'suplemento${nombreProd != null ? ' · $nombreProd' : ''}'
        : ('${v['tipo'] ?? 'servicio'}');
    // Yunque 2.34 (C-1): mismo monto que la tarjeta
    // (montoVentaMisVentas) y la moneda REAL de la fila:
    // una venta en USD se rotulaba CUP.
    final monto = montoVentaMisVentas(v);
    final moneda = v['origen'] == 'suplemento'
        ? LocalDb.monedaDe(v)
        : 'CUP';
    final montoTxt = ' · ${fmtMonto(monto)} $moneda';
    return '· $fechaCorta · $cliente · $tipo$montoTxt';
  }

  Widget _linea(String etiqueta, String valor,
      {bool negrita = false, Color? color}) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        children: [
          Expanded(child: Text(etiqueta, style: AppTexto.cuerpo)),
          Text(
            valor,
            // UI136-06: importes con cifras tabulares (tnum).
            style: AppTexto.conTabulares(AppTexto.cuerpo.copyWith(
                fontWeight:
                    negrita ? FontWeight.w700 : FontWeight.w400,
                color: color)),
          ),
        ],
      ),
    );
  }
}

/// B5 (1.23, Bloque 4): color semántico de una cifra de nómina.
/// LA MISMA regla en las dos caras (la del dueño en nomina.dart
/// y esta del entrenador): cifra a favor (positiva o cero) en
/// exito; cifra en contra (negativa: debe o falta) en error.
/// Siempre tokens de AppColores, nunca colores sueltos de
/// Material. Vive aquí porque nomina.dart ya importa esta
/// pantalla; es pura para fijarla en tests sin base de datos.
/// 1.25 T25: barra de composición de la nómina — verde lo
/// que se cobra (el neto sobre el bruto), rojo claro lo
/// descontado (adelantos + deuda). Nació en Mi Nómina y la
/// cara del dueño no la tenía: quien decide veía el neto
/// peor explicado que quien lo cobra. Ahora es UNA sola
/// pieza compartida por ambas pantallas.
class BarraComposicionNomina extends StatelessWidget {
  final double bruto;
  final double neto;
  final double descuentos;

  const BarraComposicionNomina({
    super.key,
    required this.bruto,
    required this.neto,
    required this.descuentos,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ClipRRect(
          borderRadius:
              BorderRadius.circular(AppRadio.circular),
          child: Stack(
            children: [
              Container(
                height: 10,
                color: bruto <= 0
                    ? AppColores.borde(context)
                        .withValues(alpha: 0.3)
                    : AppColores.error.withValues(alpha: 0.3),
              ),
              FractionallySizedBox(
                widthFactor:
                    bruto > 0 ? (neto / bruto).clamp(0.0, 1.0) : 0.0,
                child: Container(
                  height: 10,
                  color: AppColores.exito,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 4),
        Text(
          bruto <= 0
              ? 'Sin base este mes'
              : descuentos > 0
                  ? 'De ${fmtMonto(bruto)} brutos, descuentan '
                      '${fmtMonto(descuentos)}'
                  : 'Sin descuentos este mes',
          style: AppTexto.secundario,
        ),
      ],
    );
  }
}

Color colorCifraNomina(num monto) =>
    monto >= 0 ? AppColores.exito : AppColores.error;

/// Texto del recibo de nómina del entrenador (1.14, M5.2): el
/// mismo que la pantalla copiaba al portapapeles, con su sello de
/// vista previa y la línea de última sync. El neto nunca es
/// negativo (el exceso queda como deuda en el libro).
String textoReciboNomina({
  required String pref,
  required int clientesPagados,
  required int tarifa,
  required int dosis,
  required double comision,
  double bonos = 0,
  required double adelantosMes,
  required double deudaEntrante,
  bool mostrarConteo = true,
  required String sello,
  required String syncTexto,
  // Yunque 1.37 (B-01, fila 137-11): el libro de adelantos
  // no se pudo leer — adelantos/deuda no existen como dato
  // (los 0 del llamador son fingidos) y el neto es PARCIAL.
  bool libroFallo = false,
  // N141-01-03: la base CONGELADA de la foto de
  // liquidación: si viene, manda sobre conteo × tarifa
  // (el llamador pasa conteo/tarifa de la foto cuando la
  // foto los trae; el desglose impreso solo se compone
  // si cuadra con esta base).
  double? baseFoto,
  // P-GES-33 (GES-197 A-03/B-01): el neto YA calculado por
  // la pantalla (su resumen único). Si viene, el recibo lo
  // imprime tal cual en vez de recalcular el suyo — el
  // texto que se reenvía no puede discrepar de la tarjeta.
  double? netoResumen,
}) {
  final base = baseFoto ?? clientesPagados * tarifa.toDouble();
  // Con el libro fallido no se resta lo que no se leyó: el
  // neto parcial es base + comisión + bonos, como en la
  // tarjeta (cuyos getters también caen a 0 sin libro).
  final netoCrudo = base +
      comision +
      bonos -
      (libroFallo ? 0 : adelantosMes) -
      (libroFallo ? 0 : deudaEntrante);
  var neto = netoResumen ?? netoCrudo;
  if (neto < 0) neto = 0;
  // P-GES-33 (GES-197 A-04): si los descuentos superan los
  // ingresos, el exceso NO desaparece tras el «NETO: 0»:
  // es la deuda que pasa al mes siguiente y el recibo la
  // imprime (la suma visible tiene que cuadrar).
  final deudaRestante =
      (!libroFallo && netoCrudo < 0) ? -netoCrudo : 0.0;
  final b = StringBuffer();
  b.writeln(sello);
  b.writeln(syncTexto);
  b.writeln('Mes: $pref');
  // #1 (Argón nómina): sin permiso de cifras, la base va sin el
  // conteo global.
  // N141-01-03: con base de foto, el desglose «N × tarifa»
  // solo se imprime si cuadra con la base congelada — si
  // la foto no trae tarifa, no se inventa un desglose con
  // cifras vivas contra la base congelada.
  final desgloseCuadra = baseFoto == null ||
      (clientesPagados * tarifa.toDouble() - baseFoto).abs() < 0.01;
  if (mostrarConteo && desgloseCuadra) {
    b.writeln(
        'Base: $clientesPagados clientes × $tarifa = ${fmtMonto(base)} CUP');
  } else {
    b.writeln('Base: ${fmtMonto(base)} CUP');
  }
  // 20×20 T3 · S08-61: la comisión en cero tampoco sale
  // (el recibo sigue la misma regla de ceros).
  if (comision != 0 || dosis != 0) {
    b.writeln('Comisión dosis: $dosis dosis = ${fmtMonto(comision)} CUP');
  }
  if (libroFallo) {
    // B-01: sin lectura del libro no hay cero que enseñar
    // (la tarjeta pinta «—») y el neto se rotula PARCIAL
    // con su aviso, no ESTIMADO bueno.
    // 1.38 (ARGON-137 B3): los BONOS salen del mismo libro
    // que falló — el 0 del llamador es fingido y no se
    // imprime como un cero real: «Bonos: —», como
    // adelantos y deuda.
    b.writeln('Bonos: —');
    b.writeln('Adelantos del mes: —');
    b.writeln('Deuda arrastrada: —');
    // P-GES-33 (GES-197 A-06): el fallo va PRIMERO, antes
    // de la cifra — el neto parcial no se lee como bueno y
    // luego se matiza.
    b.writeln('Este neto NO descuenta adelantos ni deuda: '
        'no se pudieron leer.');
    b.writeln('NETO PARCIAL: ${fmtMonto(neto)} CUP');
  } else {
    // Yunque 1.37 (B-04): el signo del bono sale de
    // fmtBonoConSigno, como en la pantalla — el '+' fijo
    // imprimía «Bonos: +-500 CUP» con un bono negativo.
    // S08-61: bonos, adelantos y deuda en cero NO se
    // imprimen (fuera el «-+0 CUP» y el «-0 CUP»).
    if (bonos != 0) {
      b.writeln('Bonos: ${fmtBonoConSigno(bonos)} CUP');
    }
    // 1.39 (Argón M5-08): adelantos negativo = devolución.
    if (adelantosMes != 0) {
      b.writeln(adelantosMes < 0
          ? 'Devolución de adelanto: +${fmtMonto(-adelantosMes)} CUP'
          : 'Adelantos del mes: -${fmtMonto(adelantosMes)} CUP');
    }
    if (deudaEntrante != 0) {
      b.writeln('Deuda arrastrada: -${fmtMonto(deudaEntrante)} CUP');
    }
    b.writeln('NETO ESTIMADO: ${fmtMonto(neto)} CUP');
    if (deudaRestante > 0) {
      b.writeln('Deuda que pasa al mes siguiente: '
          '${fmtMonto(deudaRestante)} CUP');
    }
  }
  b.writeln('El pago se hace el último día del mes.');
  return b.toString();
}


/// 1.25 T79: totales de mis ventas del mes [prefijoMes]
/// ('AAAA-MM') separados por tipo: dosis/servicios
/// Monto de UNA fila de «Mis ventas» según su forma REAL en
/// el espejo (Yunque 2.34, C-1): la fila de SERVICIO no trae
/// monto/precio/total — trae `precio_unitario` × `cantidad`
/// (la misma regla de ServiciosScreen); la de SUPLEMENTO se
/// valora por el total REGISTRADO (totalVentaRegistrado: la
/// columna total manda; si falta, precio × cantidad). La
/// cadena vieja (monto ?? precio ?? total) dejaba «Dosis»
/// SIEMPRE en 0 y «Suplementos» en el unitario, y el test
/// T79 no lo cazaba porque sembraba filas con una clave
/// `monto` que el espejo real no tiene.
double montoVentaMisVentas(Map<String, dynamic> v) {
  if (v['origen'] == 'suplemento') return totalVentaRegistrado(v);
  return ((v['precio_unitario'] as num?)?.toDouble() ?? 0) *
      ((v['cantidad'] as num?)?.toDouble() ?? 0);
}

/// contra suplementos, con sus conteos. La clasificación
/// es la de la lista (`origen`); el monto sale de
/// [montoVentaMisVentas], como en `_textoVenta`. Las
/// tarjetas se rotulan CUP: las ventas de suplemento en USD
/// no se suman ni se cuentan aquí (sumarlas como CUP era el
/// otro brazo de C-1); la fila individual sí las muestra,
/// con su moneda.
({
  double dosis,
  double suplementos,
  int nDosis,
  int nSuplementos,
  // P-GES-33 (GES-197 B-03): la bolsa visible de filas que
  // NO entran en los totales (sin monto / sin fecha) y el
  // conteo de las USD con su importe en su moneda.
  int nSinMonto,
  int nSinFecha,
  double usd,
  int nUsd,
}) totalesVentasMesPorTipo(
    List<Map<String, dynamic>> ventas, String prefijoMes) {
  var dosis = 0.0;
  var suplementos = 0.0;
  var nDosis = 0;
  var nSuplementos = 0;
  var nSinMonto = 0;
  var nSinFecha = 0;
  var usd = 0.0;
  var nUsd = 0;
  for (final v in ventas) {
    final fecha = '${v['fecha'] ?? v['creada_en'] ?? ''}';
    // P-GES-33 (GES-197 A-12): la fila sin fecha ya no se
    // excluye EN SILENCIO: va a la bolsa y la pantalla la
    // cuenta.
    if (fecha.isEmpty) {
      nSinFecha++;
      continue;
    }
    if (prefijoMes.isNotEmpty && !fecha.startsWith(prefijoMes)) {
      continue;
    }
    final monto = montoVentaMisVentas(v);
    final esReverso = v['reverso_de'] != null;
    if (v['origen'] == 'suplemento') {
      // Las USD se cuentan como filas con su moneda, fuera
      // de los totales CUP (decisión C-1).
      if (LocalDb.monedaDe(v) == 'USD') {
        usd += monto;
        nUsd++;
        continue;
      }
      // P-GES-33: sin monto legible no es una venta
      // contable: va a la bolsa, no suma un cero fingido.
      if (!esReverso && monto <= 0) {
        nSinMonto++;
        continue;
      }
      suplementos += monto;
      // P-GES-33 (GES-197 A-10): el reverso de suplemento
      // NETEA el conteo como el de dosis — venta + reverso
      // del mismo mes cuentan 0, no 2 con importe neto 0.
      nSuplementos += esReverso ? -1 : 1;
    } else {
      // P-GES-33 (GES-197 A-12): precio o cantidad
      // ausentes = monto no legible: a la bolsa.
      if (!esReverso &&
          (v['precio_unitario'] == null || v['cantidad'] == null)) {
        nSinMonto++;
        continue;
      }
      dosis += monto;
      // Yunque 3 (K2-2): el reverso de servicio netea el
      // dinero (cantidad negativa) pero contaba como una
      // venta MÁS: dosis vendida y reversada el mismo mes se
      // leía «2 ventas · 0 CUP». El conteo netea con el
      // mismo signo que el dinero (−1 por reverso): la
      // pareja del mismo mes da 0 y el reverso de un original
      // del mes anterior deja −1 en este, como su importe.
      nDosis += esReverso ? -1 : 1;
    }
  }
  return (
    dosis: dosis,
    suplementos: suplementos,
    nDosis: nDosis,
    nSuplementos: nSuplementos,
    nSinMonto: nSinMonto,
    nSinFecha: nSinFecha,
    usd: usd,
    nUsd: nUsd,
  );
}

/// 1.29 (Oleada 4, barrido de diálogos): «Pedir adelanto»
/// (FA-03) como StatefulWidget DUEÑO de sus controladores,
/// dispuestos en dispose() — el patrón de la casa. Devuelve
/// los textos recortados al enviar; null al cancelar.
class _DialogoPedirAdelanto extends StatefulWidget {
  const _DialogoPedirAdelanto();

  @override
  State<_DialogoPedirAdelanto> createState() =>
      _DialogoPedirAdelantoState();
}

class _DialogoPedirAdelantoState extends State<_DialogoPedirAdelanto> {
  final _montoCtrl = TextEditingController();
  final _motivoCtrl = TextEditingController();

  // 1.30 (Oleada 2): puerta blanda anti-duplicado — el primer
  // toque con una viva idéntica solo enseña el aviso; el
  // segundo («Pedir igual») devuelve los datos y el llamador
  // encola. Editar cualquier campo rearme la puerta.
  bool _avisoIgual = false;
  bool _consultando = false;

  // 1.36 H-B1 (136-321): errores DENTRO del diálogo.
  String? _errorMonto;
  String? _errorMotivo;

  @override
  void dispose() {
    _montoCtrl.dispose();
    _motivoCtrl.dispose();
    super.dispose();
  }

  void _rearmarAviso() {
    if (_avisoIgual) setState(() => _avisoIgual = false);
  }

  Future<void> _enviar() async {
    // 136-321: validar ANTES de cerrar — el llamador ya no
    // recibe datos inválidos que avisar fuera de contexto.
    final montoPre = int.tryParse(_montoCtrl.text.trim());
    setState(() {
      _errorMonto = (montoPre == null ||
              montoPre <= 0 ||
              montoPre > 100000)
          ? 'Escribe un monto entero mayor que 0 (máx. 100000).'
          : null;
      _errorMotivo = _motivoCtrl.text.trim().isEmpty
          ? 'Escribe el motivo del adelanto.'
          : null;
    });
    if (_errorMonto != null || _errorMotivo != null) return;
    if (!_avisoIgual) {
      final monto = int.tryParse(_montoCtrl.text.trim());
      final motivo = _motivoCtrl.text.trim();
      if (monto != null && monto > 0 && motivo.isNotEmpty) {
        setState(() => _consultando = true);
        var igual = false;
        var comprobacionFallo = false;
        try {
          igual = await SolicitudesAdelantoService.instance
              .tieneVivaIgual(
                  monto: monto.toDouble(), motivo: motivo);
        } catch (e) {
          // P-GES-05 (1.48): la comprobación que FALLA no vale
          // como «no hay duplicado» (antes el catch vacío
          // dejaba igual=false y la solicitud salía como si se
          // hubiera comprobado). No se envía: se dice y se
          // puede reintentar.
          AppLog.error('mi_nomina', 'adelanto_dup_no_verificable',
              d: '$e');
          comprobacionFallo = true;
        }
        if (!mounted) return;
        setState(() => _consultando = false);
        if (comprobacionFallo) {
          setState(() => _errorMonto =
              'No se pudo comprobar si ya pediste este adelanto. '
              'No se envió: toca de nuevo para reintentar.');
          return;
        }
        if (igual) {
          setState(() => _avisoIgual = true);
          return;
        }
      }
    }
    if (!mounted) return;
    Navigator.of(context).pop((
      monto: _montoCtrl.text.trim(),
      motivo: _motivoCtrl.text.trim(),
    ));
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Pedir adelanto'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          // 1.32 (O2F2, Pieza 4): la petición de adelanto
          // también se teclea con el pad en modo entero; el
          // aviso de duplicado se rearma igual que con el
          // tecleo de antes.
          CampoMontoPad(
            etiqueta: 'Monto (CUP, pesos enteros)',
            valor: _montoCtrl.text,
            sufijo: 'CUP',
            onTap: () async {
              // P-GES-33 (GES-197 A-14): mientras se
              // comprueba el duplicado, los campos no se
              // pueden editar — no se envía con valores
              // distintos de los comprobados.
              if (_consultando) return;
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
              _rearmarAviso();
            },
          ),
          if (_errorMonto != null) ...[
            const SizedBox(height: AppEspacio.xs),
            // F2B-17: UN solo sistema de errores en el diálogo
            // (ErrorInline de la casa, como el del motivo).
            ErrorInline(_errorMonto!),
          ],
          const SizedBox(height: AppEspacio.md),
          TextField(
            controller: _motivoCtrl,
            // P-GES-33 (GES-197 A-14): bloqueado durante la
            // comprobación, como el monto.
            enabled: !_consultando,
            onChanged: (_) {
              _rearmarAviso();
              if (_errorMotivo != null) {
                setState(() => _errorMotivo = null);
              }
            },
            decoration: InputDecoration(
              // F2B-17: motivo obligatorio, con ejemplo y
              // espacio para escribirlo entero; el contador
              // solo aparece al escribir (no «0/120» en vacío).
              labelText: 'Motivo (obligatorio)',
              hintText: 'Ej: gasto imprevisto de la casa',
              border: const OutlineInputBorder(),
              errorText: _errorMotivo,
              counterText: _motivoCtrl.text.isEmpty ? '' : null,
            ),
            maxLines: 2,
            maxLength: 120,
          ),
          const SizedBox(height: AppEspacio.sm),
          const Text(
            'La solicitud la decide el dueño. Mientras esté '
            'pendiente NO descuenta de tu nómina.',
            style: AppTexto.secundario,
          ),
          if (_avisoIgual) ...[
            const SizedBox(height: AppEspacio.sm),
            Text(
              'Ya tienes una solicitud igual sin resolver. '
              'Si la quieres pedir de todos modos, toca '
              '«Pedir igual».',
              style: AppTexto.secundario
                  .copyWith(color: AppColores.alertaTexto(context)),
            ),
          ],
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancelar'),
        ),
        FilledButton(
          onPressed: _consultando ? null : _enviar,
          // P-GES-33 (GES-197 A-14): el botón DICE que está
          // comprobando (antes se deshabilitaba en silencio
          // y el envío parecía colgado).
          child: Text(_consultando
              ? 'Comprobando…'
              : _avisoIgual
                  ? 'Pedir igual'
                  : 'Enviar solicitud'),
        ),
      ],
    );
  }
}
