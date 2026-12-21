/// Hub operativo de turnos (24/25): UN solo lugar para el día.
///
/// Reúne lo que hoy vive en pantallas separadas:
/// - Quién está de turno en cada franja (programado ⊕ apertura
///   viva, con la misma resolución que la app de clientes).
/// - Abrir / cerrar MI turno (entrenador).
/// - Pendiente a entregar (mío para el entrenador; por entrenador
///   para el dueño, con salto al Arqueo).
/// No sustituye al hub de Horario y turnos (patrón semanal y
/// calendario de excepciones): ese configura, este opera el día.
library;

import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:uuid/uuid.dart';

import '../auth.dart';
import '../localdb.dart';
import '../permisos_entrenador.dart';
import '../negocio.dart';
import '../sync.dart';
import '../tiempo.dart';
import '../turno_service.dart';
import '../turnos_resolucion.dart';
import 'app_bar.dart';
import 'arqueo.dart';
import 'cierre_turno.dart';
import 'avatar_entrenador.dart';
import 'componentes.dart';
import 'diseno.dart';
import 'mi_turno.dart';
import 'permisos_ui.dart';
import 'horario_turnos.dart';
import 'turnos_calendario.dart'
    show CalendarioTurnosScreen, colorChipEntrenador;
import 'turno_abrir.dart';
import '../errores_sync.dart';
import '../app_log.dart';

class HubTurnosScreen extends StatefulWidget {
  const HubTurnosScreen({super.key});
  @override
  State<HubTurnosScreen> createState() => _HubTurnosScreenState();
}

class _HubTurnosScreenState extends State<HubTurnosScreen> {
  bool _cargando = true;
  bool _procesando = false;
  // 1.25 T01: la carga fallida se DICE. Antes el catch
  // apagaba el spinner y la pantalla pintaba sus listas
  // vacías («Nada pendiente.») como si fueran el dato:
  // un fallo disfrazado de "todo bien".
  bool _errorCarga = false;
  bool _errorPendientes = false;
  // 1.50 (A9d-23): los cierres sintéticos locales no se
  // pudieron leer: una franja cerrada en este teléfono
  // puede pintarse abierta — se DECLARA, no se traga.
  bool _errorCierres = false;
  // Panel Terra B1 (bloqueante): _hoy nace inicializado. Antes era
  // `late` y solo se asignaba en el setState de éxito de _cargar:
  // si una lectura fallaba antes, el catch apagaba el spinner y el
  // siguiente build leía _hoy sin inicializar (LateInitializationError).
  DateTime _hoy = ahoraHabana();
  String? _franjaActual;
  Map<int, Map<String, String?>> _patron = {};
  Map<String, Map<String, String?>> _excepciones = {};
  List<AperturaTurno> _aperturas = [];
  List<Map<String, dynamic>> _cierres = [];
  // 1.28 (M3-B5): las filas CRUDAS del espejo de aperturas,
  // para componer el detalle real de cualquier día al
  // tocarlo (las resueltas de _aperturasPorDia no traen la
  // hora de cierre ni el id de la fila).
  List<Map<String, dynamic>> _aperturasEspejo = [];
  // 1.28 (M3-B2): la comprobación de cierres a demanda va en
  // curso (deshabilita el botón y enseña su progreso).
  bool _comprobando = false;
  // SL-11 (G12-6): la tarjeta de contingencia «¿Un cierre no
  // baja?» nace PLEGADA; este es su estado de despliegue.
  bool _ayudaCierreAbierta = false;
  // UI136-15: el segundo plegado del hub, con el mismo
  // patrón propio que el de arriba (antes era un
  // ExpansionTile suelto conviviendo con él).
  bool _ayudaHubAbierta = false;
  // 1.28 (M3-A7): aperturas resueltas por día de la semana
  // visible (clave: fecha ISO), para que el mapa de calor
  // cuente lo que de verdad pasó CADA día y no solo lo de hoy.
  Map<String, List<AperturaTurno>> _aperturasPorDia = {};
  // P-GES-59: la cobertura de hoy resuelta UNA sola vez en
  // _cargar (con el turno local vivo incluido en las
  // aperturas): la línea de tiempo, las tarjetas de franja,
  // las suplencias y la hoja de hoy se pintan DESDE esta
  // lista, sin resolver el día otra vez por cada superficie.
  CoberturaDiaTurno? _coberturaHoy;
  // P-GES-59: guarda de la suplencia — una sola operación
  // en curso; un segundo toque no apila diálogos ni ops.
  bool _guardandoSuplencia = false;
  Map<String, dynamic>? _miTurnoVisible;
  // 20×20 T4 · S10 m014a-01: mi turno se abrió con la
  // suplencia sin verificar (marca local de la apertura
  // degradada) — la tarjeta «Mi turno» lo enseña.
  bool _miTurnoNoVerificado = false;
  // Pendientes: (nombre, telegramId, cup, usd).
  List<({String nombre, int tid, double cup, double usd})> _pendientes =
      [];

  bool get _soyDueno => AuthService().isOwner;

  // 1.36 H-B3 (136-777): reloj del hub — _hoy/_franjaActual
  // nacen en _cargar y sin esto el marcador «ahora» quedaba
  // falso con la app abierta (cruzaba la franja o el día y
  // la pantalla seguía en la anterior).
  Timer? _relojHub;

  @override
  void initState() {
    super.initState();
    _cargar();
    _relojHub = Timer.periodic(const Duration(seconds: 30), (_) {
      if (!mounted) return;
      final ahora = ahoraHabana();
      final mismoDia = ahora.year == _hoy.year &&
          ahora.month == _hoy.month &&
          ahora.day == _hoy.day;
      if (!mismoDia) {
        // Cambió el día: todo el mapa depende de la fecha.
        _cargar();
      } else if (franjaDeInstante(ahora) != _franjaActual) {
        setState(() {
          _hoy = ahora;
          _franjaActual = franjaDeInstante(ahora);
        });
      }
    });
  }

  @override
  void dispose() {
    _relojHub?.cancel();
    super.dispose();
  }

  // 1.50 (A9d-18): generación de carga — el hub se recarga
  // desde el temporizador, el refresco y la vuelta de cada
  // acción: sin contador, una carga vieja podía asentarse
  // tras la nueva y pintar dinero/turno superados.
  int _genCarga = 0;

  Future<void> _cargar() async {
    final gen = ++_genCarga;
    setState(() {
      _cargando = true;
      _errorCarga = false;
      _errorPendientes = false;
      _errorCierres = false;
    });
    try {
      final hoy = ahoraHabana();
      final hoyIso = isoFechaTurno(hoy);
      final db = LocalDb.instance;
      final ajustes = await db.getAjustes();
      final patron =
          parsePatronTurnos(ajustes['horario_turnos']);
      final excepciones =
          parseExcepcionesTurnos(ajustes['horario_excepciones']);
      // 1.49 (A9d-01): el hub solo pinta la semana visible
      // (lunes a domingo de hoy): aperturas y cierres se leen
      // por rango de semana en vez del espejo entero. La
      // ventana de lectura se ensancha ±1 día porque
      // mirrorPorFecha juzga por el día de negocio Habana y
      // el hub casa por fechaDiaTurno (prefijo crudo de la
      // fecha escrita): sin zona, ambos días coinciden; con
      // zona, el día de negocio dista del escrito como mucho
      // un día. El filtro fino de abajo deja EXACTAMENTE las
      // filas con día crudo en la semana — las únicas que los
      // resolvedores del hub pueden ver (todo consumo casa
      // por fechaDiaTurno contra un día de esta semana).
      final lunesSemana =
          DateTime(hoy.year, hoy.month, hoy.day - (hoy.weekday - 1));
      final domingoSemana = DateTime(
          lunesSemana.year, lunesSemana.month, lunesSemana.day + 6);
      final lunesIso = isoFechaTurno(lunesSemana);
      final domingoIso = isoFechaTurno(domingoSemana);
      bool enSemana(dynamic v) {
        final dia = fechaDiaTurno(v);
        return dia.compareTo(lunesIso) >= 0 &&
            dia.compareTo(domingoIso) <= 0;
      }

      final desdeAmplio = isoFechaTurno(DateTime(
          lunesSemana.year, lunesSemana.month, lunesSemana.day - 1));
      final hastaAmplio = isoFechaTurno(DateTime(domingoSemana.year,
          domingoSemana.month, domingoSemana.day + 1));
      final apMirror = [
        for (final a in await db.mirrorPorFecha(
            'turnos_apertura', 'fecha_turno', desdeAmplio, hastaAmplio))
          if (enSemana(a['fecha_turno'])) a,
      ];
      final cierresEspejo = [
        for (final c in await db.mirrorPorFecha(
            'turnos_cierre', 'fecha', desdeAmplio, hastaAmplio))
          if (enSemana(c['fecha'])) c,
      ];
      // Mi turno local es más fresco que el espejo: si tengo un
      // turno abierto hoy, cuenta como apertura viva aunque el
      // espejo aún no lo traiga.
      Map<String, dynamic>? miVisible;
      if (!_soyDueno) {
        miVisible = await TurnoService.instance.turnoVisible();
      }
      // 1.28 (M3-A7): y si CERRÉ hoy en este teléfono, mi
      // apertura del espejo tampoco debe seguir «viva» hasta
      // que baje el cierre por sync (antes la franja se pintaba
      // «Abierto» con el turno ya cerrado). Se superpone un
      // cierre SINTÉTICO local — sin turno_id a propósito: la
      // correspondencia cae a fecha + franja + telegram/nombre,
      // que es exactamente lo que se quiere casar.
      final cierres = [...cierresEspejo];
      var cierresParcial = false;
      if (!_soyDueno &&
          miVisible != null &&
          '${miVisible['fecha_turno']}' == hoyIso &&
          '${miVisible['estado']}'.startsWith('cerrado')) {
        cierres.add({
          'fecha': hoyIso,
          'turno': '${miVisible['turno']}',
          'entrenador_nombre': AuthService().displayName,
          'telegram_id': AuthService().telegramId,
        });
      }
      // 1.39 (Argón M5-14): el sintético de arriba cubre solo
      // el turno VISIBLE: si cerré la mañana y abrí la tarde,
      // la apertura de la mañana seguía «viva» en el espejo.
      // Se añade un cierre sintético por CADA turno mío de
      // hoy ya cerrado en la tabla local.
      if (!_soyDueno && AuthService().telegramId != null) {
        try {
          final d = await db.db;
          final mios = await d.query('turnos',
              where: 'fecha_turno = ? AND telegram_id = ?',
              whereArgs: [hoyIso, AuthService().telegramId]);
          for (final t in mios) {
            if (!'${t['estado']}'.startsWith('cerrado')) {
              continue;
            }
            final franja = '${t['turno']}';
            final yaEsta = cierres.any((c) =>
                '${c['fecha']}' == hoyIso &&
                '${c['turno']}' == franja &&
                '${c['telegram_id']}' ==
                    '${AuthService().telegramId}');
            if (yaEsta) continue;
            cierres.add({
              'fecha': hoyIso,
              'turno': franja,
              'entrenador_nombre': AuthService().displayName,
              'telegram_id': AuthService().telegramId,
            });
          }
        } catch (e) {
          // 1.50 (A9d-23): antes este catch se tragaba el
          // fallo y una franja cerrada en este teléfono
          // podía pintarse ABIERTA sin señal: queda en la
          // bitácora y se declara en pantalla.
          cierresParcial = true;
          AppLog.error('hub_turnos', 'cierres_sinteticos_fallo',
              d: '$e');
        }
      }
      var aperturas = aperturasHoyConViva(
          aperturas: apMirror, cierres: cierres, fechaIso: hoyIso);
      if (!_soyDueno) {
        final abierto =
            await TurnoService.instance.turnoActual();
        if (abierto != null) {
          // 1.39 (Argón M5-04): pared habanera, no tryParse
          // crudo (la ventana ±45 se juzgaba en otro reloj).
          final en = parseParedHabana(
              '${abierto['hora_apertura'] ?? ''}');
          if (en != null) {
            final nombre = AuthService().displayName;
            // 1.36 H-B3 (136-778): la superposición solo
            // sustituye MI apertura de la franja ABIERTA
            // (abierto['turno'], con su ventana ±45): mis
            // aperturas de la OTRA franja se conservan —
            // antes el filtro por nombre las borraba todas
            // y el día perdía la franja ya trabajada.
            final vAbierta =
                ventanaFranja(hoy, '${abierto['turno'] ?? ''}');
            bool esDeLaFranjaAbierta(AperturaTurno a) {
              if (vAbierta == null) return true;
              final desde =
                  instanteParedDeMinutos(hoy, vAbierta.inicio - 45);
              final hasta =
                  instanteParedDeMinutos(hoy, vAbierta.fin + 45);
              return !a.aperturaEn.isBefore(desde) &&
                  a.aperturaEn.isBefore(hasta);
            }

            aperturas = [
              for (final a in aperturas)
                if (normalizarNombreTurno(a.nombre) !=
                        normalizarNombreTurno(nombre) ||
                    !esDeLaFranjaAbierta(a))
                  a,
              (
                nombre: nombre,
                aperturaEn: en,
                viva: true,
                cubreA: ('${abierto['cubre_a'] ?? ''}'.trim().isEmpty)
                    ? null
                    : '${abierto['cubre_a']}'.trim(),
              ),
            ];
          }
        }
      }
      // Pendientes: el dueño ve a cada entrenador; el entrenador
      // solo el suyo.
      final pendientes =
          <({String nombre, int tid, double cup, double usd})>[];
      var pendientesParcial = false;
      if (_soyDueno) {
        final yo = AuthService().telegramId;
        try {
          final raw = await db.getMeta('usuarios_apk');
          if (raw != null && raw.isNotEmpty) {
            for (final u in jsonDecode(raw) as List) {
              final m = Map<String, dynamic>.from(u as Map);
              final tid =
                  LocalDb.normalizarTelegramId(m['telegram_id']);
              final nombre =
                  '${m['nombre'] ?? m['username'] ?? ''}'.trim();
              if (tid == null || nombre.isEmpty || tid == yo) {
                continue;
              }
              // 20×20 T2 · B02-05: CUP y USD se esperan
              // EN PARALELO (Future.wait), no en serie:
              // mismo importe, la mitad de espera por
              // persona.
              final par = await Future.wait([
                pendienteEntrega(tid),
                pendienteEntregaUsd(tid),
              ]);
              pendientes.add((
                nombre: nombre,
                tid: tid,
                cup: par[0],
                usd: par[1],
              ));
            }
          }
        } catch (_) {
          // T01: la lista puede quedar incompleta; se
          // avisa en su sección en vez de callarlo.
          pendientesParcial = true;
        }
      } else {
        final tid = AuthService().telegramId;
        if (tid != null) {
          // 1.50 (A9d-23): la rama entrenador aísla su
          // pendiente como la del dueño (pendientesParcial):
          // antes un fallo de pendienteEntrega(Usd) caía al
          // catch general y tumbaba TODO el hub.
          try {
            // B02-05: también aquí, en paralelo.
            final par = await Future.wait([
              pendienteEntrega(tid),
              pendienteEntregaUsd(tid),
            ]);
            pendientes.add((
              nombre: AuthService().displayName,
              tid: tid,
              cup: par[0],
              usd: par[1],
            ));
          } catch (e) {
            pendientesParcial = true;
            AppLog.error('hub_turnos', 'pendiente_propio_fallo',
                d: '$e');
          }
        }
      }
      // 1.28 (M3-A7): aperturas resueltas de CADA día de la
      // semana visible, para el mapa de calor. El de hoy es la
      // lista ya compuesta arriba (con la superposición de mi
      // turno local); los demás días salen del espejo con los
      // cierres efectivos.
      final aperturasPorDia = <String, List<AperturaTurno>>{};
      final lunes =
          DateTime(hoy.year, hoy.month, hoy.day - (hoy.weekday - 1));
      for (var i = 0; i < 7; i++) {
        final dia = DateTime(lunes.year, lunes.month, lunes.day + i);
        final iso = isoFechaTurno(dia);
        aperturasPorDia[iso] = iso == hoyIso
            ? aperturas
            : aperturasHoyConViva(
                aperturas: apMirror, cierres: cierres, fechaIso: iso);
      }
      // P-GES-59: la cobertura de hoy se resuelve AQUÍ, una
      // sola vez, con las aperturas ya compuestas (espejo +
      // mi turno local vivo superpuesto arriba).
      final coberturaHoy = resolverCoberturaDia(
        fecha: hoy,
        patron: patron,
        excepciones: excepciones,
        aperturas: aperturas,
        aperturasDia: [
          for (final a in apMirror)
            if ('${a['fecha_turno'] ?? ''}' == hoyIso) a,
        ],
        cierres: cierres,
      );
      // 20×20 T4 · S10 m014a-01: la marca de no
      // verificado de mi turno (meta local por turno_id).
      final miNoVerificado = miVisible == null
          ? false
          : await turnoMarcadoNoVerificado(
              '${miVisible['turno_id'] ?? ''}');
      // 1.50 (A9d-18): solo publica la carga vigente.
      if (!mounted || gen != _genCarga) return;
      setState(() {
        _hoy = hoy;
        _franjaActual = franjaDeInstante(hoy);
        _patron = patron;
        _excepciones = excepciones;
        _aperturas = aperturas;
        _aperturasEspejo = apMirror;
        _cierres = cierres;
        _coberturaHoy = coberturaHoy;
        _aperturasPorDia = aperturasPorDia;
        _miTurnoVisible = miVisible;
        _miTurnoNoVerificado = miNoVerificado;
        _pendientes = pendientes;
        _errorPendientes = pendientesParcial;
        _errorCierres = cierresParcial;
        _cargando = false;
      });
    } catch (_) {
      // 1.50 (A9d-18): el fallo de una carga superada no
      // enciende el error sobre la carga nueva.
      if (mounted && gen == _genCarga) {
        setState(() {
          _cargando = false;
          _errorCarga = true;
        });
      }
    }
  }

  void _snack(String texto) {
    if (!mounted) return;
    mostrarSnack(context, texto);
  }

  Future<void> _abrir() async {
    // G#34 (Hy4): la guarda se marca ANTES del await del
    // permiso — con el doble toque, dos flujos pasaban el
    // permiso en paralelo y solapaban dos diálogos de
    // suplencia (el turno no se duplicaba: abrirTurnoAtomico
    // devuelve creado=false; el daño era el doble diálogo).
    if (_procesando) return;
    setState(() => _procesando = true);
    try {
    // 1.25 cierre (autoauditoría ronda 2): abrir turno
    // cuelga de can_gestionar_turnos, como en Home y
    // Mi Turno (el hub no lo comprobaba). El cierre ya
    // la trae dentro de cerrarTurnoConDialogo.
    if (!await permisoOperativoOkConRefresco(context,
        () => PermisosEntrenador().canGestionarTurnos, 'gestionar turnos')) {
      return;
    }
      // F9: al abrir se puede marcar a quién se cubre.
      final abiertoOk = await abrirTurnoConSuplente(context);
      if (!abiertoOk) return;
      _snack('Turno abierto.');
      await _cargar();
    } catch (e) {
      AppLog.error('hub_turnos', 'abrir_turno_fallo', d: '$e');
      _snack('No se pudo abrir el turno: ${mensajeErrorAmable(e)}');
    } finally {
      if (mounted) setState(() => _procesando = false);
    }
  }

  Future<void> _cerrar() async {
    // (1.36 H-A2 136-776) guarda síncrona antes del primer
    // await: un segundo toque no apila dos diálogos de cierre.
    if (_procesando) return;
    setState(() => _procesando = true);
    try {
      // 1.25 T84: el cierre vive en cierre_turno.dart,
      // compartido con Mi Turno (una sola implementación
      // del preparar → confirmar → cerrar).
      final cerrado = await cerrarTurnoConDialogo(context);
      if (cerrado) {
        _snack('Turno cerrado.');
        await _cargar();
      }
    } catch (e) {
      AppLog.error('hub_turnos', 'cerrar_turno_fallo', d: '$e');
      _snack('No se pudo cerrar el turno: ${mensajeErrorAmable(e)}');
    } finally {
      if (mounted) setState(() => _procesando = false);
    }
  }

  String _hora(String? iso) {
    // 1.39 (Argón M5-04): horaCorta de la casa (convierte
    // con aHabana si el ISO trae zona); el substring crudo
    // pintaba la hora UTC como si fuera habanera.
    if (iso == null || iso.length < 16) return '—';
    return horaCorta(iso);
  }

  /// P-GES-59: la franja de hoy desde la cobertura resuelta
  /// una sola vez en _cargar. El respaldo (resolver aquí)
  /// solo cubre el primer pintado antes de que la carga
  /// deje la cobertura en el estado.
  CoberturaFranjaTurno _franjaCobertura(String franja) {
    final c = _coberturaHoy;
    if (c != null) {
      for (final f in c.franjas) {
        if (f.franja == franja) return f;
      }
    }
    final e = estadoFranjaCompleto(
      fecha: _hoy,
      franja: franja,
      patron: _patron,
      excepciones: _excepciones,
      aperturas: _aperturas,
      cierres: _cierres,
    );
    return (
      franja: franja,
      programado: e.programado,
      mostrado: e.mostrado,
      cubriendo: e.cubriendo,
      estado: e.estado,
      entradas: const <EntradaDiaTurno>[],
    );
  }

  Widget _filaFranja(String franja, String titulo) {
    final est = _franjaCobertura(franja);
    final esActual = _franjaActual == franja;
    final estadoTexto = switch (est.estado) {
      'abierto' => 'Abierto',
      'cerrado' => 'Cerrado',
      _ => 'Sin abrir',
    };
    return Tarjeta(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  '$titulo${esActual ? ' · ahora' : ''}',
                  style: AppTexto.subtitulo,
                ),
              ),
              Text(estadoTexto, style: AppTexto.cuerpo),
            ],
          ),
          const SizedBox(height: 4),
          Row(
            children: [
              const Text('De turno: ', style: AppTexto.cuerpo),
              if (est.mostrado != null) ...[
                // 1.25 T83: la foto del entrenador (o su
                // inicial con su color), no solo un punto.
                AvatarEntrenador(
                    nombre: est.mostrado!, tamano: 26),
                const SizedBox(width: AppEspacio.sm),
              ],
              Flexible(
                child: Text(
                  '${est.mostrado ?? 'Sin asignar'}'
                  '${est.cubriendo ? ' (cubriendo)' : ''}',
                  style: AppTexto.cuerpo,
                ),
              ),
            ],
          ),
          if (est.programado != null &&
              est.programado != est.mostrado)
            Text('Programado: ${est.programado}',
                style: AppTexto.secundario),
        ],
      ),
    );
  }

  /// 1.25 T82: la franja horizontal del día.
  Widget _lineaDeTiempo() {
    final vM = ventanaFranja(_hoy, 'manana');
    final vT = ventanaFranja(_hoy, 'tarde');
    if (vM == null && vT == null) return const SizedBox.shrink();
    final inicio = vM?.inicio ?? vT!.inicio;
    var fin = vM?.fin ?? 0;
    if (vT != null && vT.fin > fin) fin = vT.fin;
    if (fin <= inicio) return const SizedBox.shrink();
    final ahoraMin = _hoy.hour * 60 + _hoy.minute;

    // 1.49 (A9d-16): el ancho llega por parámetro desde el
    // LayoutBuilder (antes vivía en un campo del State que
    // se ASIGNABA durante el build: un rebuild concurrente
    // podía pintar la franja con el ancho del build
    // anterior).
    Widget bloque(({int inicio, int fin}) v, String franja, double ancho) {
      // P-GES-59: la misma cobertura única de _cargar.
      final mostrado = _franjaCobertura(franja).mostrado;
      final color = mostrado != null
          ? colorChipEntrenador(mostrado)
          : AppColores.error;
      final fracIni = (v.inicio - inicio) / (fin - inicio);
      final fracFin = (v.fin - inicio) / (fin - inicio);
      return Positioned(
        left: fracIni * ancho,
        width: (fracFin - fracIni) * ancho,
        top: 0,
        bottom: 0,
        child: Container(
          margin: const EdgeInsets.symmetric(horizontal: 1),
          decoration: BoxDecoration(
            color: color.withValues(alpha: 0.30),
            border: Border.all(color: color, width: 1),
            borderRadius: BorderRadius.circular(AppRadio.sm),
          ),
          alignment: Alignment.center,
          child: Text(
            mostrado ?? 'Sin cubrir',
            style: AppTexto.minuscula.copyWith(
                fontWeight: FontWeight.w700,
                color: AppColores.texto(context)),
            overflow: TextOverflow.ellipsis,
          ),
        ),
      );
    }

    return Tarjeta(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          LayoutBuilder(
            builder: (context, cons) {
              // UI136-08: la franja crece con la escala de
              // letra (a 1,45× el nombre no cabe en 34 dp).
              final escala =
                  MediaQuery.textScalerOf(context).scale(1);
              return SizedBox(
                height: 34 * escala.clamp(1.0, 1.45),
                child: Stack(
                  clipBehavior: Clip.none,
                  children: [
                    if (vM != null) bloque(vM, 'manana', cons.maxWidth),
                    if (vT != null) bloque(vT, 'tarde', cons.maxWidth),
                    if (ahoraMin >= inicio && ahoraMin <= fin)
                      Positioned(
                        left: (ahoraMin - inicio) /
                                (fin - inicio) *
                                cons.maxWidth -
                            1,
                        top: -4,
                        bottom: -4,
                        child: Container(
                          width: 2.5,
                          color: AppColores.naranja,
                        ),
                      ),
                  ],
                ),
              );
            },
          ),
          const SizedBox(height: AppEspacio.xs),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(horaMinutosLinea(inicio),
                  style: AppTexto.minuscula),
              if (ahoraMin >= inicio && ahoraMin <= fin)
                Text('▲ ahora (${horaMinutosLinea(ahoraMin)})',
                    style: AppTexto.minuscula.copyWith(
                        color: AppColores.naranja,
                        fontWeight: FontWeight.w700)),
              Text(horaMinutosLinea(fin),
                  style: AppTexto.minuscula),
            ],
          ),
        ],
      ),
    );
  }

  /// La cobertura resuelta de UN día para las superficies
  /// del hub: la misma resolución única de la hoja del día
  /// (P-GES-59) — para hoy, la compuesta en _cargar; para
  /// otro día, el resolvedor sobre sus filas crudas.
  // 1.49 (A9d-03): la cobertura de un día se memoriza por
  // iso mientras no cambien los insumos cargados (antes
  // cada build de la semana resolvía los 7 días y cada
  // resolución re-escaneaba las aperturas del espejo).
  final Map<String, CoberturaDiaTurno> _coberturaCache = {};
  Object? _coberturaCachePatron;
  Object? _coberturaCacheExcepciones;
  Object? _coberturaCacheCierres;
  Object? _coberturaCacheAperturas;

  CoberturaDiaTurno _coberturaDe(DateTime dia) {
    final iso = isoFechaTurno(dia);
    if (iso == isoFechaTurno(_hoy) && _coberturaHoy != null) {
      return _coberturaHoy!;
    }
    if (!identical(_coberturaCachePatron, _patron) ||
        !identical(_coberturaCacheExcepciones, _excepciones) ||
        !identical(_coberturaCacheCierres, _cierres) ||
        !identical(_coberturaCacheAperturas, _aperturasEspejo)) {
      _coberturaCache.clear();
      _coberturaCachePatron = _patron;
      _coberturaCacheExcepciones = _excepciones;
      _coberturaCacheCierres = _cierres;
      _coberturaCacheAperturas = _aperturasEspejo;
    }
    final enCache = _coberturaCache[iso];
    if (enCache != null) return enCache;
    final resuelta = resolverCoberturaDia(
      fecha: dia,
      patron: _patron,
      excepciones: _excepciones,
      aperturas: _aperturasPorDia[iso] ?? const <AperturaTurno>[],
      aperturasDia: [
        for (final a in _aperturasEspejo)
          if ('${a['fecha_turno'] ?? ''}' == iso) a,
      ],
      cierres: _cierres,
    );
    _coberturaCache[iso] = resuelta;
    return resuelta;
  }

  /// F3B-16 (1.48): la semana en FILAS DE DÍA — sustituye
  /// a la rejilla de calor de M5/M3-C2 (celdas de color
  /// con conteo «n/n»): siete filas (Lun–Dom) con ranuras
  /// Mañana/Tarde de ≥56 dp y el NOMBRE COMPLETO de quien
  /// trabaja cada franja, nunca solo el color. «Sin
  /// asignar» va en neutro; el domingo no tiene acción; y
  /// la leyenda solo nombra los términos PRESENTES en
  /// esta semana. Tocar una ranura suplenciable (dueño)
  /// abre la suplencia con fecha y franja en el título;
  /// cualquier otro toque abre el detalle del día, como
  /// hacía la celda.
  Widget _semanaFilas() {
    // 1.39 (Argón M5-14): aritmética de CALENDARIO, no de
    // Duration: restar 24 h × n a un instante con hora cruza
    // el cambio de horario de Cuba y la celda cae en el día
    // anterior a las 23:xx.
    final lunes =
        DateTime(_hoy.year, _hoy.month, _hoy.day - (_hoy.weekday - 1));
    final coberturas = [
      for (var i = 0; i < 7; i++)
        _coberturaDe(
            DateTime(lunes.year, lunes.month, lunes.day + i)),
    ];
    // Los términos de la leyenda: solo los que esta
    // semana usa de verdad.
    final hoy0 = DateTime(_hoy.year, _hoy.month, _hoy.day);
    var hayReal = false, hayProgramado = false, haySinAsignar = false;
    for (final c in coberturas) {
      final dia0 = DateTime(c.fecha.year, c.fecha.month, c.fecha.day);
      for (final f in c.franjas) {
        final nombre = f.mostrado;
        if (nombre == null || nombre.isEmpty) {
          haySinAsignar = true;
        } else if (dia0.isAfter(hoy0)) {
          hayProgramado = true;
        } else {
          hayReal = true;
        }
      }
    }
    return Tarjeta(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('Semana', style: AppTexto.subtitulo),
          const SizedBox(height: 8),
          for (var i = 0; i < 7; i++) ...[
            if (i > 0) const Divider(height: 20),
            _filaDiaSemana(coberturas[i]),
          ],
          if (hayReal || hayProgramado || haySinAsignar) ...[
            const SizedBox(height: 10),
            Wrap(
              spacing: AppEspacio.md,
              runSpacing: AppEspacio.xs,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                if (hayReal)
                  _terminoLeyenda(
                    marcador: Container(
                      width: 14,
                      height: 14,
                      decoration: BoxDecoration(
                        color:
                            AppColores.naranja.withValues(alpha: 0.45),
                        borderRadius: BorderRadius.circular(3),
                      ),
                    ),
                    texto: 'Lo que pasó',
                  ),
                if (hayProgramado)
                  _terminoLeyenda(
                    marcador: Container(
                      width: 14,
                      height: 14,
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(3),
                        border: Border.all(
                            color: AppColores.naranja, width: 1.5),
                      ),
                    ),
                    texto: 'Lo programado',
                  ),
                if (haySinAsignar)
                  _terminoLeyenda(
                    marcador: Container(
                      width: 14,
                      height: 14,
                      decoration: BoxDecoration(
                        color: AppColores.borde(context),
                        borderRadius: BorderRadius.circular(3),
                      ),
                    ),
                    texto: 'Sin asignar',
                  ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  Widget _terminoLeyenda({required Widget marcador, required String texto}) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        marcador,
        const SizedBox(width: 6),
        Text(texto, style: AppTexto.metadato),
      ],
    );
  }

  /// F3B-16: una fila de día de la semana — su nombre
  /// completo, su fecha y sus ranuras; el domingo se
  /// declara cerrado y no ofrece ninguna acción.
  Widget _filaDiaSemana(CoberturaDiaTurno cobertura) {
    const nombresDia = [
      'Lunes', 'Martes', 'Miércoles', 'Jueves', 'Viernes',
      'Sábado', 'Domingo',
    ];
    final dia = cobertura.fecha;
    final esHoy = dia.year == _hoy.year &&
        dia.month == _hoy.month &&
        dia.day == _hoy.day;
    final esDomingo = dia.weekday == 7;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Text(
              nombresDia[dia.weekday - 1],
              style: AppTexto.subtitulo.copyWith(
                  color: esHoy ? AppColores.textoNaranja(context) : null),
            ),
            const SizedBox(width: AppEspacio.sm),
            Text('${dia.day}/${dia.month}', style: AppTexto.metadato),
            if (esHoy) ...[
              const SizedBox(width: AppEspacio.sm),
              Text('hoy',
                  style: AppTexto.metadato.copyWith(
                      color: AppColores.textoNaranja(context),
                      fontWeight: FontWeight.bold)),
            ],
          ],
        ),
        const SizedBox(height: 6),
        if (esDomingo)
          // Domingo sin acción: la fila lo dice y no se toca.
          Container(
            constraints: const BoxConstraints(minHeight: 56),
            alignment: Alignment.centerLeft,
            child: Text('Cerrado',
                style: AppTexto.secundario.copyWith(
                    color: AppColores.textoSecundario(context))),
          )
        else
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (var i = 0; i < cobertura.franjas.length; i++) ...[
                if (i > 0) const SizedBox(width: AppEspacio.sm),
                Expanded(
                    child: _ranuraFranja(dia, cobertura.franjas[i])),
              ],
              // Sábado (solo mañana): la segunda columna
              // queda vacía para que la ranura no se estire
              // a lo ancho como si fuera el día entero.
              if (cobertura.franjas.length == 1)
                const Expanded(child: SizedBox()),
            ],
          ),
      ],
    );
  }

  /// F3B-16: una ranura de franja (≥56 dp): franja, nombre
  /// completo de quien la trabaja o «Sin asignar» en
  /// neutro, y la suplencia cuando alguien cubre a otro.
  Widget _ranuraFranja(DateTime dia, CoberturaFranjaTurno f) {
    final nombre = f.mostrado;
    final sinAsignar = nombre == null || nombre.isEmpty;
    return Material(
      color: sinAsignar
          ? AppColores.superficieHundida(context)
          : AppColores.naranja.withValues(alpha: 0.12),
      borderRadius: BorderRadius.circular(AppRadio.md),
      child: InkWell(
        borderRadius: BorderRadius.circular(AppRadio.md),
        // 1.50 B8a-10: destino ÚNICO — la misma ranura ya
        // no abre dos pantallas distintas según quién la
        // toque (suplencia para el dueño, detalle para el
        // resto): siempre abre la hoja del día, que ya
        // trae su propio botón de suplencia para el dueño.
        onTap: () => _abrirDetalleDia(dia),
        child: Container(
          constraints: const BoxConstraints(minHeight: 56),
          padding: const EdgeInsets.symmetric(
              horizontal: AppEspacio.md, vertical: AppEspacio.sm),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Text(f.franja == 'manana' ? 'Mañana' : 'Tarde',
                  style: AppTexto.metadato),
              Text(
                sinAsignar ? 'Sin asignar' : nombre,
                style: AppTexto.cuerpo.copyWith(
                    fontWeight: FontWeight.w600,
                    color: sinAsignar
                        ? AppColores.textoSecundario(context)
                        : null),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              if (f.cubriendo &&
                  f.programado != null &&
                  f.programado != f.mostrado)
                Text('cubre a ${f.programado}',
                    style: AppTexto.minuscula,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis),
            ],
          ),
        ),
      ),
    );
  }


  /// 1.28 (M3-B5): la hoja del día tocado en el mapa semanal:
  /// por franja, lo programado y lo que DE VERDAD pasó (quién
  /// abrió, a qué hora, si cerró, a quién cubría). P-GES-59:
  /// compuesta con resolverCoberturaDia — la misma
  /// resolución única que pinta el resto del hub — sobre las
  /// filas crudas del espejo de ESE día. El dueño puede
  /// además registrar la suplencia de ese día (la misma
  /// excepción que escribe el calendario) si el día aún la
  /// admite.
  Future<void> _abrirDetalleDia(DateTime dia) async {
    final iso = isoFechaTurno(dia);
    final apsDia = [
      for (final a in _aperturasEspejo)
        if ('${a['fecha_turno'] ?? ''}' == iso) a,
    ];
    // P-GES-59: la hoja se alimenta de la MISMA resolución
    // que pinta el hub: para hoy, la cobertura única de
    // _cargar; para otro día, el mismo resolvedor sobre las
    // aperturas de ese día. Nada de un segundo camino.
    final cobertura = (iso == isoFechaTurno(_hoy) && _coberturaHoy != null)
        ? _coberturaHoy!
        : resolverCoberturaDia(
            fecha: dia,
            patron: _patron,
            excepciones: _excepciones,
            aperturas: _aperturasPorDia[iso] ?? const <AperturaTurno>[],
            aperturasDia: apsDia,
            cierres: _cierres,
          );
    final detalle = cobertura.franjas;
    final esFuturo =
        dia.isAfter(DateTime(_hoy.year, _hoy.month, _hoy.day));
    // P-GES-59: la suplencia solo se ofrece donde aún se
    // puede registrar (hoy no empezada o días futuros).
    final suplenciables = franjasSuplenciables(dia, ahoraHabana());
    if (!mounted) return;
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(
              AppEspacio.lg, 0, AppEspacio.lg, AppEspacio.lg),
          // 1.36 H-B3 (136-772): el detalle del día rueda —
          // con varias aperturas por franja y texto grande
          // la columna fija desbordaba la hoja.
          child: SingleChildScrollView(
              child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                dia.weekday == 7
                    ? 'Domingo ${dia.day}/${dia.month}/${dia.year}'
                    : '${dia.day}/${dia.month}/${dia.year}',
                style: AppTexto.subtitulo,
              ),
              const SizedBox(height: 10),
              if (dia.weekday == 7)
                const Text('El gym no abre los domingos.',
                    style: AppTexto.cuerpo)
              else
                for (final d in detalle) ...[
                  Text(
                    d.franja == 'manana' ? '🌅 Mañana' : '🌇 Tarde',
                    style: AppTexto.cuerpo
                        .copyWith(fontWeight: FontWeight.bold),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    d.programado == null
                        ? 'Programado: sin asignar'
                        : 'Programado: ${d.programado}',
                    style: AppTexto.secundario,
                  ),
                  if (d.entradas.isEmpty && !esFuturo)
                    const Text('No abrió nadie.',
                        style: AppTexto.secundario),
                  for (final e in d.entradas)
                    Padding(
                      padding: const EdgeInsets.only(top: 2),
                      child: Text(
                        '✓ ${e.nombre} abrió ${e.apertura}'
                        // 1.36 H-B3 (136-794): cerrado sin
                        // hora = cierre administrativo (la
                        // hora ya no se fabrica en la
                        // resolución desde creada_en).
                        '${e.cerrado ? (e.cierre != null ? ' · cerró ${e.cierre}' : ' · cierre administrativo') : ' · sin cerrar'}'
                        '${e.cubreA != null ? ' · cubre a ${e.cubreA}' : ''}',
                        style: AppTexto.cuerpo,
                      ),
                    ),
                  const SizedBox(height: 10),
                ],
              if (_soyDueno && suplenciables.isNotEmpty) ...[
                const SizedBox(height: 4),
                OutlinedButton.icon(
                  icon: const Icon(Icons.swap_horiz_rounded),
                  label: const Text('Marcar suplencia de este día'),
                  onPressed: () async {
                    Navigator.of(ctx).pop();
                    await _marcarSuplencia(dia, suplenciables);
                  },
                ),
              ],
            ],
              )),
        ),
      ),
    );
  }

  /// 1.28 (M3-B5), solo dueño: registra la excepción del día
  /// (quién trabaja una franja, o nadie) por la MISMA vía que
  /// el calendario de excepciones: op `ajuste` con la clave
  /// horario_excepciones + escritura local inmediata. La
  /// suplencia queda visible al momento en todo el hub.
  ///
  /// P-GES-59: solo para hoy no empezada o días futuros
  /// ([franjas] ya viene filtrada por [franjasSuplenciables]);
  /// los candidatos van por telegram_id (nunca deduplicados
  /// por nombre); el diálogo no preselecciona ni franja ni
  /// persona; antes de escribir se confirma el cambio
  /// anterior→nuevo y «dejar sin cubrir» pide una segunda
  /// confirmación en peligro; todo en UNA sola operación
  /// con guarda (un segundo toque no apila nada).
  Future<void> _marcarSuplencia(DateTime dia, List<String> franjas,
      {String? franjaInicial}) async {
    if (_guardandoSuplencia) return;
    _guardandoSuplencia = true;
    try {
      final List<SuplenteTurno> candidatos;
      try {
        candidatos = await otrosEntrenadores();
      } catch (e) {
        _snack('No se pudo cargar la lista de entrenadores: '
            '${mensajeErrorAmable(e)}');
        return;
      }
      if (!mounted) return;
      if (candidatos.isEmpty) {
        _snack('No hay entrenadores conocidos para asignar.');
        return;
      }
      final r = await showDialog<({String franja, SuplenteTurno? suplente})>(
        context: context,
        builder: (_) => _DialogoSuplenciaDia(
          candidatos: candidatos,
          franjas: franjas,
          // F2B-21: el contexto (la fecha tocada) viaja al diálogo.
          dia: dia,
          // F3B-16: desde una ranura, la franja tocada nace
          // elegida y el título la nombra.
          franjaInicial: franjaInicial,
        ),
      );
      if (r == null || !mounted) return;
      // La franja pudo empezar mientras el diálogo estaba
      // abierto: se revalida contra el reloj antes de
      // confirmar (la guarda es del instante de escribir).
      if (!franjasSuplenciables(dia, ahoraHabana()).contains(r.franja)) {
        _snack('Esa franja ya empezó: ya no admite suplencia.');
        return;
      }
      final anterior = programadoEn(
        fecha: dia,
        franja: r.franja,
        patron: _patron,
        excepciones: _excepciones,
      );
      final etiquetaFranja = r.franja == 'manana' ? 'Mañana' : 'Tarde';
      final fechaTxt = '${dia.day}/${dia.month}/${dia.year}';
      final nuevoTxt = r.suplente?.nombre ?? 'sin nadie';
      final confirma = await DialogoApp.confirmar(
        context,
        titulo: 'Confirmar suplencia',
        mensaje: '$etiquetaFranja del $fechaTxt: '
            'antes ${anterior ?? 'sin nadie'} → ahora $nuevoTxt.',
        aceptar: 'Confirmar',
        icono: Icons.swap_horiz_rounded,
      );
      if (!confirma || !mounted) return;
      if (r.suplente == null) {
        // Segunda confirmación, en peligro: dejar la franja
        // sin cubrir deja el gym sin entrenador esa franja.
        final confirmaSinCubrir = await DialogoApp.confirmar(
          context,
          titulo: '¿Dejar la franja sin cubrir?',
          mensaje: 'La $etiquetaFranja del $fechaTxt quedará '
              'sin entrenador. La app de clientes lo mostrará '
              'así.',
          aceptar: 'Dejar sin cubrir',
          icono: Icons.warning_amber_rounded,
          peligro: true,
        );
        if (!confirmaSinCubrir || !mounted) return;
      }
      var copia = <String, Map<String, String?>>{
        for (final e in _excepciones.entries)
          e.key: Map<String, String?>.from(e.value),
      };
      final delDia =
          Map<String, String?>.from(copia[isoFechaTurno(dia)] ?? {});
      // El modelo de excepciones guarda el NOMBRE; la
      // identidad del elegido viajó por telegram_id hasta
      // aquí (P-GES-59).
      delDia[r.franja] = r.suplente?.nombre;
      copia[isoFechaTurno(dia)] = delDia;
      // 1.39 (Argón M5-14): podarExcepciones es PURA y
      // devuelve el mapa podado: el retorno se descartaba y
      // las excepciones viejas viajaban en cada ajuste.
      copia = podarExcepciones(copia,
          hoy: DateTime(_hoy.year, _hoy.month, _hoy.day));
      try {
        // La escritura ÚNICA de excepciones (A9d-08): la
        // misma que el calendario.
        // 1.50 (A9d-19): con la op encolada y solo el
        // espejo local fallido, la suplencia SÍ quedó
        // registrada (viajará al servidor): se avisa del
        // espejo pendiente, no «no se pudo registrar».
        final rp = await persistirExcepcionesTurnos(copia);
        unawaited(SyncEngine.instance.run());
        _snack(rp.espejoFallo
            ? 'Suplencia registrada; la copia de este '
                'teléfono se actualizará al sincronizar.'
            : r.suplente == null
                ? 'Franja sin nadie ese día.'
                : 'Suplencia registrada: ${r.suplente!.nombre} ese día.');
        await _cargar();
      } catch (e) {
        _snack('No se pudo registrar la suplencia.');
      }
    } finally {
      _guardandoSuplencia = false;
    }
  }

  /// 1.28 (M3-B2): «Comprobar cierres con el servidor» a
  /// demanda. La reconciliación ya corría sola en segundo
  /// plano (M3-A5 la sacó del camino del Home); aquí el
  /// entrenador la pide y VE su resultado en llano. La RPC
  /// lleva su timeout de 12 s en el servicio; lo local no
  /// cambia si la comprobación falla.
  Future<void> _comprobarCierres() async {
    if (_comprobando) return;
    setState(() => _comprobando = true);
    // 1.36 H-C2 (136-775): try/finally — si la
    // reconciliación LANZA (fuera de sus caminos con
    // ok=false), el spinner baja y el fallo se dice.
    try {
      final r = await TurnoService.instance.reconciliarConServidor();
      if (!mounted) return;
      _snack(textoComprobacionCierres(ok: r.ok, marcados: r.marcados));
      if (r.ok && r.marcados > 0) await _cargar();
    } catch (e) {
      if (mounted) {
        _snack('No se pudo comprobar los cierres: '
            '${mensajeErrorAmable(e)}');
      }
    } finally {
      if (mounted) setState(() => _comprobando = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: appBarIron(
        // 1.50 B8a-04: con su ruta de origen (Mostrador).
        // 1.51 (B8b-08): «Todos los turnos», como su puerta.
        'Todos los turnos',
        rutaPadre: 'Mostrador',
        acciones: [
          IconButton(
            icon: const Icon(Icons.refresh_rounded),
            tooltip: 'Actualizar',
            onPressed: _cargando ? null : _cargar,
          ),
        ],
      ),
      body: _cargando
          ? const EstadoCargando(texto: 'Cargando turnos…')
          : ListView(
              padding: const EdgeInsets.all(AppEspacio.lg),
              children: [
                Text(
                  'Hoy ${_hoy.day}/${_hoy.month}/${_hoy.year}'
                  '${_franjaActual == null ? ' · fuera de horario' : ''}',
                  style: AppTexto.subtitulo,
                ),
                const SizedBox(height: 12),
                // 1.25 T82: el día como UNA línea de
                // tiempo — los bloques de cada franja con
                // su entrenador, el «ahora» marcado y los
                // huecos sin cubrir en rojo suave.
                if (!_errorCarga) _lineaDeTiempo(),
                if (_errorCarga) ...[
                  Tarjeta(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          '⚠️ No se pudo cargar la información '
                          'de turnos. Lo que se ve abajo puede '
                          'estar incompleto o desactualizado.',
                          style: AppTexto.cuerpo,
                        ),
                        const SizedBox(height: 8),
                        FilledButton(
                          onPressed: _cargar,
                          child: const Text('Reintentar'),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),
                ],
                // 1.50 B8a-01: «Mi turno» sube AQUÍ, tras la
                // línea de tiempo — Abrir/Cerrar turno es la
                // primera/última acción del entrenador y
                // vivía bajo suplencias, la semana y la
                // comprobación de cierres.
                // Mi turno (entrenador).
                if (!_soyDueno) ...[
                  const SizedBox(height: 8),
                  Tarjeta(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text('Mi turno',
                            style: AppTexto.subtitulo),
                        const SizedBox(height: 8),
                        Builder(
                          builder: (_) {
                            // P-GES-59 + contrato de carga
                            // honesta (P-GES-08): con la carga
                            // fallida NO se afirma «no tienes
                            // turno» — el estado no se conoce.
                            if (_errorCarga) {
                              return const Text(
                                'No se pudo cargar tu turno. '
                                'Actualiza con el botón de arriba.',
                                style: AppTexto.cuerpo,
                              );
                            }
                            final v = _miTurnoVisible;
                            final estado = '${v?['estado'] ?? ''}';
                            if (v == null) {
                              return const Text(
                                'No tienes turno hoy.',
                                style: AppTexto.cuerpo,
                              );
                            }
                            if (estado.startsWith('abierto')) {
                              final cubre =
                                  '${v['cubre_a'] ?? ''}'.trim();
                              return Column(
                                crossAxisAlignment:
                                    CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    'Abierto a las ${_hora('${v['hora_apertura']}')} '
                                    '(${v['turno'] ?? ''}).',
                                    style: AppTexto.cuerpo,
                                  ),
                                  // 1.39 (Argón M5-09): abierto
                                  // con su hora de cierre ya
                                  // pasada = sin cerrar, y la
                                  // tarjeta lo AVISA (el botón
                                  // de cerrar ya vive aquí).
                                  if (turnoSinCerrarPasadaSuHora(
                                      v, ahoraHabana()))
                                    Text(
                                      'Sin cerrar: ya pasó la hora '
                                      'de cierre de su franja.',
                                      style: AppTexto.cuerpo.copyWith(
                                          color:
                                              AppColores.alertaTexto(
                                                  context)),
                                    ),
                                  if (cubre.isNotEmpty)
                                    Text(
                                      'Cubres a $cubre.',
                                      style: AppTexto.secundario,
                                    ),
                                  // 20×20 T4 · S10 m014a-01:
                                  // la marca de la apertura
                                  // degradada, a la vista.
                                  if (_miTurnoNoVerificado)
                                    Text(
                                      'Suplencia sin verificar: '
                                      'el turno se abrió con la '
                                      'lista de entrenadores '
                                      'guardada.',
                                      style: AppTexto.cuerpo.copyWith(
                                          color:
                                              AppColores.alertaTexto(
                                                  context)),
                                    ),
                                  TextButton(
                                    onPressed: () async {
                                      await marcarCubreA(context);
                                      await _cargar();
                                    },
                                    child: Text(cubre.isEmpty
                                        ? 'Marcar a quién cubro'
                                        : 'Cambiar a quién cubro'),
                                  ),
                                ],
                              );
                            }
                            if (estado.startsWith('cerrado')) {
                              return const Text(
                                'Turno de hoy cerrado.',
                                style: AppTexto.cuerpo,
                              );
                            }
                            // 1.36 H-B3 (136-779): el estado
                            // lleva acción directa — antes
                            // era texto muerto y el cierre
                            // quedaba a dos pantallas.
                            return Column(
                              crossAxisAlignment:
                                  CrossAxisAlignment.start,
                              children: [
                                const Text(
                                  'Turno anterior sin cerrar.',
                                  style: AppTexto.cuerpo,
                                ),
                                TextButton(
                                  // P-GES-59: refresco al
                                  // volver — si en Mi Turno
                                  // se cerró el turno, esta
                                  // tarjeta no puede seguir
                                  // pintando el estado viejo.
                                  onPressed: () async {
                                    await Navigator.of(context)
                                        .push(
                                      RutaIron(
                                        builder: (_) =>
                                            const MiTurnoScreen(),
                                      ),
                                    );
                                    if (mounted) await _cargar();
                                  },
                                  child: const Text(
                                      'Ver y cerrar en Mi Turno'),
                                ),
                              ],
                            );
                          },
                        ),
                        const SizedBox(height: 8),
                        // F2B-20: domingo sin «Abrir turno» —
                        // el gym no abre y el botón lo contradecía.
                        if (!_errorCarga &&
                            _miTurnoVisible == null &&
                            _hoy.weekday == DateTime.sunday)
                          const Text(
                            'Hoy es domingo: el gym no abre.',
                            style: AppTexto.cuerpo,
                          ),
                        if (!_errorCarga &&
                            !(_miTurnoVisible == null &&
                                _hoy.weekday == DateTime.sunday) &&
                            (_miTurnoVisible == null ||
                                '${_miTurnoVisible!['estado'] ?? ''}'
                                    .startsWith('abierto')))
                          FilledButton(
                            onPressed: _procesando
                                ? null
                                : (_miTurnoVisible != null &&
                                        '${_miTurnoVisible!['estado'] ?? ''}'
                                            .startsWith('abierto')
                                    ? _cerrar
                                    : _abrir),
                            child: Text(_procesando
                                ? 'Trabajando…'
                                : (_miTurnoVisible != null
                                    ? 'Cerrar turno'
                                    : 'Abrir turno')),
                          ),
                      ],
                    ),
                  ),
                ],
                // DES-TU-06 (aprobada por Jc 2026-11-21): la
                // tarjeta «Hoy trabajan» SALE — decía por
                // tercera vez quién trabaja hoy (ya lo dicen
                // la línea de tiempo y las tarjetas de
                // franja, que son las que llevan estado). La
                // suplencia se sigue diciendo en su tarjeta
                // de franja.
                // G-A-34 (1.39): con error de carga, las
                // franjas NO se pintan como dato («Sin
                // asignar» sería mentira): la tarjeta de
                // error con reintento de arriba es la única
                // verdad de esta zona.
                if (!_errorCarga) ...[
                if (_hoy.weekday == 7)
                  const Tarjeta(
                    child: Text(
                      'Domingo: el gym no abre. Abajo sigue el '
                      'pendiente a entregar.',
                      style: AppTexto.cuerpo,
                    ),
                  )
                else ...[
                  _filaFranja('manana', 'Mañana'),
                  const SizedBox(height: 8),
                  if (_hoy.weekday != 6) ...[
                    _filaFranja('tarde', 'Tarde'),
                    const SizedBox(height: 8),
                  ],
                ],
                ],
                // F9: suplencias de hoy (quién cubre a quién).
                // P-GES-59: salen de la cobertura única, no
                // de una pasada aparte sobre las aperturas.
                Builder(builder: (_) {
                  final suplen =
                      _coberturaHoy?.suplencias ?? const [];
                  if (suplen.isEmpty) return const SizedBox.shrink();
                  return Padding(
                    padding: const EdgeInsets.only(bottom: AppEspacio.sm),
                    child: Tarjeta(
                      child: Column(
                        crossAxisAlignment:
                            CrossAxisAlignment.start,
                        children: [
                          for (final a in suplen)
                            Text(
                              '🔁 ${a.nombre} cubre a ${a.cubreA}',
                              style: AppTexto.cuerpo,
                            ),
                        ],
                      ),
                    ),
                  );
                }),
                // G-A-34: la semana tampoco se pinta como
                // dato («0/2») con la carga fallida.
                if (!_errorCarga) _semanaFilas(),
                // 1.28 (M3-B2): comprobar los cierres con el
                // servidor A DEMANDA (el entrenador la pide y
                // ve el resultado; antes solo corría sola en
                // segundo plano y su efecto era invisible).
                if (!_soyDueno) ...[
                  const SizedBox(height: 8),
                  // SL-11 (G12-6): la comprobación es
                  // CONTINGENCIA, no contenido diario: va
                  // PLEGADA (regla anti-regueros de Jc). El
                  // título resume su estado y al desplegar
                  // el «Comprobar» sigue accesible.
                  // Plegado propio (Align heightFactor 0 +
                  // ClipRect), no ExpansionTile: el contenido
                  // queda en el árbol con alto pintado CERO y
                  // sin recibir toques (contrato M3-B2/C2:
                  // «Comprobar» vive en el hub), pero no
                  // ocupa espacio permanente.
                  _PlegableHub(
                    titulo: '¿Un cierre no baja?',
                    abierto: _ayudaCierreAbierta,
                    alTocar: () => setState(() =>
                        _ayudaCierreAbierta = !_ayudaCierreAbierta),
                    hijo: Column(
                                crossAxisAlignment:
                                    CrossAxisAlignment.start,
                                children: [
                                  const Text(
                                    'Compruébalo con el servidor. '
                                    'Si el servidor no responde, '
                                    'lo de este teléfono no '
                                    'cambia.',
                                    style: AppTexto.cuerpo,
                                  ),
                                  const SizedBox(height: 8),
                                  OutlinedButton.icon(
                                    icon: _comprobando
                                        ? const SizedBox(
                                            width: 16,
                                            height: 16,
                                            child:
                                                CircularProgressIndicator(
                                                    strokeWidth:
                                                        2),
                                          )
                                        : const Icon(Icons
                                            .cloud_sync_rounded),
                                    label: const Text('Comprobar'),
                                    onPressed: _comprobando
                                        ? null
                                        : _comprobarCierres,
                                  ),
                                ],
                              ),
                  ),
                ],
                const SizedBox(height: 8),
                const SizedBox(height: 12),
                // DES-TU-05 (1.38, regla 4 de Jc): la sección
                // «Pendiente a entregar» solo aparece si hay
                // un pendiente real (> 0) o un error que
                // contar; las filas en cero y la tarjeta
                // «Nada pendiente.» no ocupan la pantalla.
                if (_errorCarga ||
                    _errorPendientes ||
                    _pendientes.any((p) => p.cup > 0 || p.usd > 0)) ...[
                  const Text('Pendiente a entregar',
                      style: AppTexto.subtitulo),
                  const SizedBox(height: 8),
                ],
                if (_errorCarga)
                  const Tarjeta(
                    child: Text(
                        'Sin datos: la carga falló, no es que '
                        'no haya pendientes.',
                        style: AppTexto.cuerpo),
                  )
                else if (_pendientes.isEmpty && !_errorPendientes)
                  // DES-TU-05: sin pendientes, sin tarjeta.
                  const SizedBox.shrink()
                else
                  for (final p in _pendientes)
                    if (p.cup > 0 || p.usd > 0)
                    Padding(
                      padding: const EdgeInsets.only(bottom: AppEspacio.sm),
                      child: Tarjeta(
                        child: InkWell(
                          // NOTA (P-GES-59): el entrenador
                          // vuelve con refresco (su fila lleva
                          // a Mi Turno). La preselección del
                          // dueño (P-GES-20) se construyó en
                          // la 1.50 (B8a-12): ArqueoScreen ya
                          // la acepta y abre el detalle.
                          onTap: () async {
                            await Navigator.of(context).push(
                              RutaIron(
                                // 1.50 B8a-12 (P-GES-20): el
                                // dueño salta con ESTE
                                // entrenador preseleccionado.
                                builder: (_) => _soyDueno
                                    ? ArqueoScreen(
                                        entrenadorPreseleccionado:
                                            p.tid)
                                    : const MiTurnoScreen(),
                              ),
                            );
                            if (!_soyDueno && mounted) {
                              await _cargar();
                            }
                          },
                          child: Row(
                            children: [
                              Expanded(
                                child: Text(p.nombre,
                                    style: AppTexto.cuerpo),
                              ),
                              // F2B-20: en la fila de pendiente
                              // manda el IMPORTE, y no se pinta
                              // «0 CUP» cuando la fila existe
                              // solo por el USD.
                              Text(
                                [
                                  if (p.cup > 0)
                                    '${fmtMonto(p.cup)} CUP',
                                  if (p.usd > 0)
                                    '${fmtMonto(p.usd)} USD',
                                ].join(' + '),
                                style: AppTexto.subtitulo.copyWith(
                                    fontWeight: FontWeight.bold,
                                    fontFeatures: const [
                                      FontFeature.tabularFigures()
                                    ]),
                              ),
                              // 1.36 H-B3 (136-779): token de
                              // la casa, no Colors.grey crudo.
                              Icon(Icons.chevron_right_rounded,
                                  color: AppColores.textoSecundario(
                                      context),
                                  size: 18),
                            ],
                          ),
                        ),
                      ),
                    ),
                if (_errorPendientes && !_errorCarga) ...[
                  const Tarjeta(
                    child: Text(
                        '⚠️ No se pudieron calcular todos los '
                        'pendientes: la lista puede estar '
                        'incompleta. Actualiza con el botón '
                        'de arriba.',
                        style: AppTexto.cuerpo),
                  ),
                  const SizedBox(height: 12),
                ],
                if (_errorCierres && !_errorCarga) ...[
                  const Tarjeta(
                    child: Text(
                        '⚠️ No se pudieron leer los cierres '
                        'guardados en este teléfono: una franja '
                        'ya cerrada podría verse abierta. '
                        'Actualiza con el botón de arriba.',
                        style: AppTexto.cuerpo),
                  ),
                  const SizedBox(height: 12),
                ],
                const SizedBox(height: 12),
                // SL-11 (G12-4): fuera la tarjeta que abría el
                // otro hub («Horario y turnos (patrón y
                // calendario)»): era una SEGUNDA puerta al
                // mismo calendario desde este hub (ese hub
                // trae la suya) y con la de abajo sumaban dos
                // caminos duplicados. Aquí queda UNA sola
                // puerta al calendario: la de «Plan y ajustes»
                // de abajo. El hub de configuración sigue
                // alcanzable desde Administración.
                // T3 (estéticas 1.19): explicación del hub,
                // 1.25 T80: el dueño configura SIN salir
                // del hub — el plan y los ajustes viven
                // también aquí, bajo el día. La pantalla
                // intermedia del Panel deja de ser el
                // único camino al patrón.
                if (_soyDueno) ...[
                  const EncabezadoSeccion(
                      titulo: 'Plan y ajustes de turnos'),
                  Tarjeta(
                    onTap: () => Navigator.of(context).push(
                      RutaIron(
                        builder: (_) =>
                            const HorarioTurnosScreen(),
                      ),
                    ),
                    child: const Row(
                      children: [
                        Icon(Icons.calendar_view_week_rounded,
                            color: AppColores.naranja),
                        SizedBox(width: AppEspacio.md),
                        Expanded(
                          child: Text('Patrón semanal',
                              style: AppTexto.cuerpo),
                        ),
                        Icon(Icons.chevron_right_rounded),
                      ],
                    ),
                  ),
                  const SizedBox(height: AppEspacio.sm),
                  Tarjeta(
                    onTap: () => Navigator.of(context).push(
                      RutaIron(
                        builder: (_) =>
                            const CalendarioTurnosScreen(),
                      ),
                    ),
                    child: const Row(
                      children: [
                        Icon(Icons.edit_calendar_rounded,
                            color: AppColores.naranja),
                        SizedBox(width: AppEspacio.md),
                        Expanded(
                          child: Text(
                              'Calendario de excepciones',
                              style: AppTexto.cuerpo),
                        ),
                        Icon(Icons.chevron_right_rounded),
                      ],
                    ),
                  ),
                ],
                // plegable para no ocupar sitio a diario.
                // UI136-15: con el PATRÓN PROPIO del hub
                // (ListTile + ClipRect/Align), el mismo que
                // «¿Un cierre no baja?» — antes este era un
                // ExpansionTile suelto y la pantalla tenía
                // dos mecanismos de plegado conviviendo.
                const SizedBox(height: 12),
                _PlegableHub(
                  titulo: '¿Cómo funciona este hub?',
                  abierto: _ayudaHubAbierta,
                  alTocar: () => setState(() =>
                      _ayudaHubAbierta = !_ayudaHubAbierta),
                  hijo: const Text(
                              // SL-11 (G12-4): sin re-explicar
                              // la precedencia (programado vs
                              // apertura real): esa explicación
                              // vive UNA sola vez, en el hub de
                              // configuración.
                              'Arriba ves quién está de turno hoy en '
                              'cada franja. Abrir y Cerrar son tu '
                              'turno del día; al cerrar solo se '
                              'registra el cierre: el pendiente se '
                              'liquida en Caja, al entregarlo. '
                              '«Pendiente a entregar» es el '
                              'efectivo que falta por entregar de la '
                              'caja. El patrón semanal y el calendario '
                              'de excepciones se configuran abajo, en '
                              '«Plan y ajustes de turnos».',
                              style: AppTexto.cuerpo,
                            ),
                ),
              ],
            ),
    );
  }
}

/// 1.49 (A9d-10): el plegable propio del hub, ÚNICO: las
/// dos ayudas («¿Un cierre no baja?» y «¿Cómo funciona
/// este hub?») construían a mano la misma cáscara
/// (Tarjeta + ListTile + ClipRect/Align con heightFactor).
/// El contrato se conserva: contenido en el árbol con
/// alto pintado cero y sin toques cuando está plegado.
class _PlegableHub extends StatelessWidget {
  const _PlegableHub({
    required this.titulo,
    required this.abierto,
    required this.alTocar,
    required this.hijo,
  });

  final String titulo;
  final bool abierto;
  final VoidCallback alTocar;
  final Widget hijo;

  @override
  Widget build(BuildContext context) {
    return Tarjeta(
      padding: EdgeInsets.zero,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ListTile(
            title: Text(titulo, style: AppTexto.cuerpo),
            trailing: Icon(abierto
                ? Icons.expand_less_rounded
                : Icons.expand_more_rounded),
            onTap: alTocar,
          ),
          ClipRect(
            child: Align(
              heightFactor: abierto ? 1 : 0,
              alignment: Alignment.topCenter,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(
                    AppEspacio.lg, 0, AppEspacio.lg, AppEspacio.md),
                child: hijo,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 1.28 (M3-B5): el diálogo de la suplencia de un día desde
/// el hub (franja + quién la trabaja, o nadie). Sin
/// controladores de texto: la elección sale de listas, así
/// que no hay nada que disponer.
///
/// P-GES-59: SIN franja ni persona preseleccionadas — el
/// diálogo abre vacío y Guardar solo se habilita cuando
/// ambas elecciones son explícitas («Sin nadie» también
/// es una elección, no el valor por defecto). Los
/// candidatos se identifican por telegram_id: dos
/// entrenadores con el mismo nombre son dos opciones.
class _DialogoSuplenciaDia extends StatefulWidget {
  const _DialogoSuplenciaDia({
    required this.candidatos,
    required this.franjas,
    required this.dia,
    this.franjaInicial,
  });

  /// F2B-21: el día tocado en el hub — el título lo nombra.
  final DateTime dia;

  /// F3B-16: la franja tocada en la fila del día, si el
  /// diálogo nace desde una ranura: nace elegida (el
  /// llamador solo la pasa si sigue suplenciable).
  final String? franjaInicial;

  final List<SuplenteTurno> candidatos;

  /// Franjas que aún admiten suplencia (hoy no empezadas
  /// o día futuro), ya filtradas por el llamador.
  final List<String> franjas;

  @override
  State<_DialogoSuplenciaDia> createState() =>
      _DialogoSuplenciaDiaState();
}

class _DialogoSuplenciaDiaState extends State<_DialogoSuplenciaDia> {
  // P-GES-59: nada preseleccionado — SALVO la franja que
  // se tocó en la fila del día (F3B-16), que es la
  // elección que el toque ya hizo.
  String? _franja;

  @override
  void initState() {
    super.initState();
    final inicial = widget.franjaInicial;
    if (inicial != null && widget.franjas.contains(inicial)) {
      _franja = inicial;
    }
  }

  /// telegram_id elegido; -1 = «Sin nadie» (elección
  /// explícita); null = aún sin elegir.
  int? _elegidoTid;

  bool get _completo => _franja != null && _elegidoTid != null;

  SuplenteTurno? get _suplenteElegido {
    if (_elegidoTid == null || _elegidoTid == -1) return null;
    for (final c in widget.candidatos) {
      if (c.tid == _elegidoTid) return c;
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      // F2B-21: título con la FECHA concreta, no «este día».
      // F3B-16: con franja elegida, el título la nombra
      // también (fecha y franja, como se tocó en la fila).
      title: Text('Suplencia · ${fmtFecha(isoFechaTurno(widget.dia))}'
          '${_franja != null ? ' · ${_franja == 'manana' ? 'Mañana' : 'Tarde'}' : ''}'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('Franja', style: AppTexto.etiqueta),
          const SizedBox(height: 6),
          Wrap(
            spacing: 8,
            children: [
              for (final f in widget.franjas)
                ChoiceChip(
                  label: Text(f == 'manana' ? 'Mañana' : 'Tarde'),
                  selected: _franja == f,
                  onSelected: (_) => setState(() => _franja = f),
                ),
            ],
          ),
          const SizedBox(height: 14),
          const Text('Quién la trabaja', style: AppTexto.etiqueta),
          const SizedBox(height: 6),
          SelectorIron<int?>(
            valor: _elegidoTid,
            pista: 'Elige quién la trabaja',
            tituloPanel: 'Quién la trabaja',
            opciones: [
              const OpcionSelector<int?>(-1, 'Sin nadie'),
              for (final c in widget.candidatos)
                OpcionSelector<int?>(c.tid, c.nombre),
            ],
            alCambiar: (v) => setState(() => _elegidoTid = v),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancelar'),
        ),
        FilledButton(
          onPressed: _completo
              ? () => Navigator.of(context).pop((
                    franja: _franja!,
                    suplente: _suplenteElegido,
                  ))
              : null,
          child: const Text('Guardar'),
        ),
      ],
    );
  }
}
