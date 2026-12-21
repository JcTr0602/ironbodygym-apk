// lib/ui/turnos_calendario.dart
// v1.8.0 — Editor único de Turnos, vista Calendario: cada día
// muestra la resolución patrón ⊕ excepción; tocar un día edita
// SOLO ese día (excepción) sin tocar el patrón. Sustituye a la
// pantalla de «Turnos manuales» (absorbidos como excepciones,
// migración T4 de Argón): la fuente de verdad pasa a ser el
// ajuste `horario_excepciones`, validado por el servidor con
// poda móvil de 180 días (T3) y publicado junto al patrón.
//
// Solo el dueño edita; los días pasados son de solo lectura y el
// domingo está cerrado (sin excepciones, como manda el validador).
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:uuid/uuid.dart';

import '../app_log.dart';
import '../auth.dart';
import '../errores_sync.dart';
import '../localdb.dart';
import '../tiempo.dart';
import '../turno_service.dart';
import '../turnos_resolucion.dart';
import 'app_bar.dart';
import 'componentes.dart';
import 'diseno.dart';

class CalendarioTurnosScreen extends StatefulWidget {
  const CalendarioTurnosScreen({super.key});

  @override
  State<CalendarioTurnosScreen> createState() =>
      _CalendarioTurnosScreenState();
}

/// T2 (estéticas 1.19): color estable por entrenador para los
/// chips del calendario — mismo nombre, mismo color todo el mes.
/// Los dos entrenadores del gym tienen color fijo y distinto; el
/// resto cae por hash del nombre.
Color colorChipEntrenador(String? nombre) {
  final n = (nombre ?? '').trim().toLowerCase();
  if (n.isEmpty) return Colors.grey;
  if (n.contains('duany')) return AppColores.naranja;
  if (n.contains('gabriel')) return AppColores.info;
  const paleta = [
    AppColores.exito,
    AppColores.alerta,
    AppColores.info,
    AppColores.naranja,
  ];
  var h = 0;
  for (final u in n.runes) {
    h = (h * 31 + u) % 1000003;
  }
  return paleta[h % paleta.length];
}

class _CalendarioTurnosScreenState extends State<CalendarioTurnosScreen> {
  static const _diasCortos = ['Lun', 'Mar', 'Mié', 'Jue', 'Vie', 'Sáb', 'Dom'];
  static const _meses = [
    'enero', 'febrero', 'marzo', 'abril', 'mayo', 'junio',
    'julio', 'agosto', 'septiembre', 'octubre', 'noviembre',
    'diciembre'
  ];

  bool _cargando = true;
  // SL-11 (G12-1): la carga fallida se DICE con EstadoError:
  // antes el catch mudo dejaba patrón y excepciones vacíos y
  // el mes se pintaba como si nadie trabajara nunca.
  bool _errorCarga = false;
  bool _guardando = false;
  late DateTime _mes;
  Map<int, Map<String, String?>> _patron = {};
  Map<String, Map<String, String?>> _excepciones = {};
  List<String> _entrenadores = [];

  /// 1.25 T81: las aperturas REALES del espejo, por
  /// fecha ISO — la marca de lo que pasó de verdad.
  Map<String, List<Map<String, dynamic>>> _aperturasPorDia = {};

  @override
  void initState() {
    super.initState();
    final hoy = ahoraHabana();
    _mes = DateTime(hoy.year, hoy.month);
    _cargar();
  }

  static String _visible(String bruto) {
    final n = bruto.trim();
    if (n.length <= 1) return n.toUpperCase();
    return '${n[0].toUpperCase()}${n.substring(1)}';
  }

  Future<void> _cargar() async {
    try {
      final aj = await LocalDb.instance.getAjustes();
      _patron = parsePatronTurnos(aj['horario_turnos']);
      _excepciones = parseExcepcionesTurnos(aj['horario_excepciones']);
      // Canon de nombres (mismo criterio que el editor del
      // patrón): usuarios APK + nombres ya usados, para que un
      // nombre huérfano siga siendo visible (y marcable).
      final canon = <String, String>{};
      String registrar(String bruto) => canon.putIfAbsent(
          bruto.trim().toLowerCase(), () => _visible(bruto));
      try {
        final raw = await LocalDb.instance.getMeta('usuarios_apk');
        if (raw != null && raw.isNotEmpty) {
          for (final u in jsonDecode(raw) as List) {
            final m = Map<String, dynamic>.from(u as Map);
            // 1.39 (Argón M5-14): el selector de entrenadores
            // no ofrece al dueño/admin ni a cuentas
            // bloqueadas (como nombresOtrosEntrenadores).
            // 1.50 (A9d-22): por el predicado ÚNICO
            // (usuarioApkExcluidoDeTurnos: rol con trim y
            // bloqueado en cualquier codificación) y con
            // lectura de nombre tolerante, sin casts.
            if (usuarioApkExcluidoDeTurnos(m)) continue;
            final nom = '${m['nombre'] ?? ''}'.trim();
            final base = nom.isNotEmpty
                ? nom
                : '${m['username'] ?? ''}';
            if (base.trim().isNotEmpty) registrar(base);
          }
        }
      } catch (_) {}
      for (final franjas in _patron.values) {
        for (final n in franjas.values) {
          if (n != null) registrar(n);
        }
      }
      for (final franjas in _excepciones.values) {
        for (final n in franjas.values) {
          if (n != null) registrar(n);
        }
      }
      _entrenadores = canon.values.toList();
      // 1.25 T81: las aperturas reales para contrastar
      // programado vs real en los días pasados.
      // F02-PB (z14_turnos-1): un fallo de aperturas deja
      // rastro y marca la carga como fallida — nunca se
      // pinta como calendario normal sin señal.
      var falloAperturas = false;
      try {
        final aps =
            await LocalDb.instance.allMirror('turnos_apertura');
        final porDia = <String, List<Map<String, dynamic>>>{};
        for (final a in aps) {
          final f = '${a['fecha_turno'] ?? ''}';
          if (f.isEmpty) continue;
          porDia.putIfAbsent(f, () => []).add(a);
        }
        _aperturasPorDia = porDia;
      } catch (e) {
        falloAperturas = true;
        AppLog.error('turnos_calendario', 'aperturas_fallo',
            d: '$e');
      }
      if (mounted) setState(() => _errorCarga = falloAperturas);
    } catch (_) {
      if (mounted) setState(() => _errorCarga = true);
    }
    if (mounted) setState(() => _cargando = false);
  }

  // 1.50 (A9d-21): guarda SÍNCRONA de reentrada del
  // guardado (la de _guardando es de pintado: llega con el
  // setState, tras el primer await del llamador).
  bool _guardandoSync = false;

  /// [previas]: copia profunda de las excepciones ANTES
  /// de la edición en curso (G-A-33): si el guardado
  /// falla, se restaura para que el calendario no pinte
  /// como guardada una excepción que nunca se guardó.
  /// Devuelve true SOLO si quedó guardado (1.50 A9d-21:
  /// el diálogo se cierra tras guardar bien; con fallo
  /// queda abierto y lo editado se puede reintentar).
  /// 20×20 T3 · m011a-01: [previas] es OBLIGATORIA —
  /// con el parámetro opcional, un llamador que lo
  /// omitiera dejaba la mutación sin revertir y el
  /// finally repintaba como guardada una edición
  /// fallida (incluido el caso del mapa vacío).
  Future<bool> _guardar(
      {required Map<String, Map<String, String?>> previas}) async {
    if (_guardandoSync) return false;
    _guardandoSync = true;
    setState(() => _guardando = true);
    try {
      final podadas = podarExcepciones(_excepciones);
      // La escritura ÚNICA de excepciones (A9d-08).
      // 1.50 (A9d-19): si la op ya se encoló y solo falló
      // el espejo local, NO se revierte ni se dice «no se
      // guardó»: quedó guardado y viajará; la copia local
      // se pondrá al día al sincronizar.
      final r = await persistirExcepcionesTurnos(podadas);
      _excepciones = podadas;
      if (mounted) {
        mostrarSnack(
            context,
            r.espejoFallo
                ? 'Excepciones guardadas; la copia de este '
                    'teléfono se actualizará al sincronizar'
                : 'Excepciones guardadas',
            significado: SignificadoChip.exito);
      }
      return true;
    } catch (e) {
      // G-A-33: el guardado falló → la edición NO quedó
      // guardada y el calendario no puede pintarla como
      // tal: se restaura la copia previa de las
      // excepciones (el setState del finally repinta).
      // m011a-01: la restauración ya no es condicional.
      _excepciones = previas;
      // SL-11 (G12-8): nada crudo a pantalla — mensaje amable
      // de la casa y la excepción a la bitácora.
      AppLog.error('turnos_calendario', 'guardar_excepciones_fallo',
          d: '$e');
      if (mounted) {
        mostrarSnack(context,
            'No se pudieron guardar las excepciones: ${mensajeErrorAmable(e)}',
            significado: SignificadoChip.error);
      }
      return false;
    } finally {
      _guardandoSync = false;
      if (mounted) setState(() => _guardando = false);
    }
  }

  bool _esDiaPasado(DateTime d) {
    final hoy = ahoraHabana();
    final h = DateTime(hoy.year, hoy.month, hoy.day);
    return DateTime(d.year, d.month, d.day).isBefore(h);
  }

  Future<void> _editarDia(DateTime fecha) async {
    if (fecha.weekday == 7) return;
    final iso = isoFechaTurno(fecha);
    final pasado = _esDiaPasado(fecha);
    // Estado por franja: '__patron' | '__nadie' | nombre.
    final sel = <String, String>{};
    for (final franja in const ['manana', 'tarde']) {
      if (ventanaFranja(fecha, franja) == null) continue;
      if (hayExcepcion(_excepciones, fecha, franja)) {
        final v = _excepciones[iso]![franja];
        sel[franja] = v == null ? '__nadie' : v;
      } else {
        sel[franja] = '__patron';
      }
    }
    final tieneExcepcion = _excepciones.containsKey(iso);
    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => AlertDialog(
          title: Text(
              '${_diasCortos[fecha.weekday - 1]} ${fecha.day} de '
              '${_meses[fecha.month - 1]}'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (pasado)
                  const Padding(
                    padding: EdgeInsets.only(bottom: AppEspacio.md),
                    child: Text('Día pasado: solo lectura.',
                        style: AppTexto.secundario),
                  ),
                for (final franja in sel.keys) ...[
                  Text(franja == 'manana' ? 'Mañana' : 'Tarde',
                      style: AppTexto.subtitulo),
                  const SizedBox(height: 4),
                  SelectorIronForm<String>(
                    valorInicial: sel[franja],
                    opciones: [
                      OpcionSelector(
                        '__patron',
                        'Según patrón: '
                            '${_patron[fecha.weekday]?[franja] ?? 'sin nadie'}',
                      ),
                      for (final n in _entrenadores)
                        OpcionSelector(n, n),
                      if (sel[franja] != '__patron' &&
                          sel[franja] != '__nadie' &&
                          !_entrenadores.contains(sel[franja]))
                        OpcionSelector(
                          // No nulo: el bucle solo recorre las
                          // franjas recién asignadas arriba.
                          sel[franja]!,
                          '⚠ ${sel[franja]} (ya no es '
                              'usuario de la app)',
                        ),
                      const OpcionSelector(
                        '__nadie',
                        'Sin nadie (anular la franja)',
                      ),
                    ],
                    alCambiar: pasado
                        ? null
                        : (v) => setLocal(() => sel[franja] = v!),
                  ),
                  const SizedBox(height: 12),
                ],
                if (tieneExcepcion && !pasado)
                  TextButton.icon(
                    icon: const Icon(Icons.restart_alt_rounded,
                        size: 18),
                    label: const Text('Volver al patrón (borrar '
                        'la excepción del día)'),
                    onPressed: () => setLocal(() {
                      for (final f in sel.keys) {
                        sel[f] = '__patron';
                      }
                    }),
                  ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: const Text('Cerrar'),
            ),
            if (!pasado)
              FilledButton(
                onPressed: _guardando
                    ? null
                    : () async {
                        final delDia = <String, String?>{};
                        for (final e in sel.entries) {
                          if (e.value == '__patron') continue;
                          if (e.value == '__nadie') {
                            delDia[e.key] = null;
                          } else {
                            delDia[e.key] = e.value;
                          }
                        }
                        // G-A-33: copia profunda PREVIA a
                        // mutar: si _guardar falla, restaura
                        // esta foto y la excepción editada no
                        // se pinta como guardada.
                        final previas =
                            <String, Map<String, String?>>{
                          for (final e in _excepciones.entries)
                            e.key: Map<String, String?>.from(e.value),
                        };
                        setState(() {
                          if (delDia.isEmpty) {
                            _excepciones.remove(iso);
                          } else {
                            _excepciones[iso] = delDia;
                          }
                        });
                        // F2B-22: el guardado se completa
                        // (encolado) ANTES de cerrar el diálogo:
                        // nada se pinta como hecho antes de
                        // encolar, y _guardando bloquea la
                        // pantalla mientras tanto.
                        // 1.50 (A9d-21): el diálogo se cierra
                        // SOLO si se guardó; con fallo queda
                        // abierto con lo editado para
                        // reintentar (antes se cerraba igual
                        // y la edición se perdía de vista).
                        final guardadoOk =
                            await _guardar(previas: previas);
                        if (guardadoOk && ctx.mounted) {
                          Navigator.of(ctx).pop();
                        }
                      },
                child: const Text('Guardar'),
              ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (!AuthService().isOwner) {
      return Scaffold(
        appBar: appBarIron( 'Horario y turnos'),
        body: const Center(
          child: Text('Solo el dueño puede gestionar los turnos.'),
        ),
      );
    }
    final hoy = ahoraHabana();
    // 1.49 (A9d-05): los nombres de la leyenda se resuelven
    // UNA vez por build (antes dos recorridos completos
    // del patrón y las excepciones: la guarda y el bucle).
    final nombresCalendario = _nombresEnCalendario();
    final primero = DateTime(_mes.year, _mes.month, 1);
    final diasEnMes = DateTime(_mes.year, _mes.month + 1, 0).day;
    final offset = primero.weekday - 1; // lunes = 0
    final celdas = offset + diasEnMes;
    final filas = (celdas / 7).ceil();
    return Scaffold(
      appBar: appBarIron(
        'Calendario de turnos',
        acciones: [
          // F3-21: la navegación se limita a ±6 meses (las
          // excepciones se podan a 180 días: más allá no hay
          // nada que ver ni corregir).
          IconButton(
            icon: const Icon(Icons.chevron_left_rounded),
            onPressed: _puedeRetrocederMes(hoy)
                ? () => setState(() =>
                    _mes = DateTime(_mes.year, _mes.month - 1))
                : null,
          ),
          Center(
            child: Text(
                '${_meses[_mes.month - 1]} ${_mes.year}',
                style: AppTexto.subtitulo),
          ),
          IconButton(
            icon: const Icon(Icons.chevron_right_rounded),
            onPressed: _puedeAvanzarMes(hoy)
                ? () => setState(() =>
                    _mes = DateTime(_mes.year, _mes.month + 1))
                : null,
          ),
        ],
      ),
      body: _cargando
          ? const EstadoCargando(texto: 'Cargando calendario…')
          : _errorCarga
              ? EstadoError(
                  detalle: 'No se pudo cargar el patrón ni las '
                      'excepciones de turnos.',
                  onReintentar: () {
                    setState(() => _cargando = true);
                    _cargar();
                  },
                )
              : ListView(
              padding: const EdgeInsets.all(AppEspacio.md),
              children: [
                const Text(
                  'Cada día muestra quién está programado (patrón '
                  'con las excepciones de ese día). El punto '
                  'ámbar marca los días con excepción. Toca un '
                  'día para corregirlo sin tocar el patrón.',
                  style: AppTexto.cuerpo,
                ),
                // F3-21: leyenda de colores por entrenador
                // (antes había que adivinarlos celda a celda).
                if (nombresCalendario.isNotEmpty) ...[
                  const SizedBox(height: AppEspacio.sm),
                  Wrap(
                    spacing: AppEspacio.md,
                    runSpacing: AppEspacio.xs,
                    children: [
                      for (final n in nombresCalendario)
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Container(
                              width: 9,
                              height: 9,
                              decoration: BoxDecoration(
                                color: colorChipEntrenador(n),
                                shape: BoxShape.circle,
                              ),
                            ),
                            const SizedBox(width: AppEspacio.xs),
                            Text(n.split(' ').first,
                                style: AppTexto.metadato),
                          ],
                        ),
                    ],
                  ),
                ],
                const SizedBox(height: AppEspacio.md),
                Row(
                  children: [
                    for (final d in _diasCortos)
                      Expanded(
                        child: Center(
                          child: Text(d,
                              style: AppTexto.metadato.copyWith(color: AppColores.textoSecundario(
                                      context), fontWeight: FontWeight.w700)),
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 8),
                for (var fila = 0; fila < filas; fila++)
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      for (var col = 0; col < 7; col++)
                        Expanded(
                          child: _celda(
                            context,
                            fila * 7 + col - offset + 1,
                            diasEnMes,
                            hoy,
                          ),
                        ),
                    ],
                  ),
                const SizedBox(height: AppEspacio.md),
                // 1.25 T81: leyenda de las marcas reales.
                // F2B-22: la leyenda incluye «parcial» y solo
                // se pinta si el mes VISTO tiene alguna marca.
                if (_aperturasPorDia.keys.any((k) =>
                    k.startsWith(
                        '${_mes.year}-${_mes.month.toString().padLeft(2, '0')}')))
                Wrap(
                  spacing: AppEspacio.md,
                  runSpacing: AppEspacio.xs,
                  children: [
                    for (final (color, txt) in [
                      (AppColores.exito, 'Abrió el programado'),
                      (AppColores.alerta, 'Abrió otro'),
                      (AppColores.info, 'Abrió solo una franja'),
                      (AppColores.error, 'Nadie abrió'),
                    ])
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Container(
                            width: 8,
                            height: 8,
                            decoration: BoxDecoration(
                              color: color,
                              shape: BoxShape.circle,
                            ),
                          ),
                          const SizedBox(width: AppEspacio.xs),
                          Text(txt, style: AppTexto.metadato),
                        ],
                      ),
                  ],
                ),
                // DES-TU-08: la tarjeta final de precedencia
                // SALE del calendario — la misma explicación
                // ya vive en la puerta de turnos (turnos_hub),
                // que es donde se entra.
              ],
            ),
    );
  }

  /// F3-21: nombres con color en el calendario, desde el
  /// patrón y las excepciones cargadas (para la leyenda).
  List<String> _nombresEnCalendario() {
    final nombres = <String>{};
    for (final franjas in _patron.values) {
      for (final n in franjas.values) {
        if (n != null && n.trim().isNotEmpty) nombres.add(n.trim());
      }
    }
    for (final franjas in _excepciones.values) {
      for (final n in franjas.values) {
        if (n != null && n.trim().isNotEmpty) nombres.add(n.trim());
      }
    }
    return nombres.toList()..sort();
  }

  bool _puedeRetrocederMes(DateTime hoy) =>
      DateTime(_mes.year, _mes.month - 1)
          .isAfter(DateTime(hoy.year, hoy.month - 7));

  bool _puedeAvanzarMes(DateTime hoy) =>
      DateTime(_mes.year, _mes.month + 1)
          .isBefore(DateTime(hoy.year, hoy.month + 7));

  /// T2 (estéticas 1.19): chip de franja — el color identifica al
  /// entrenador de un vistazo en todo el mes.
  Widget _chipTurno(String letra, String? nombre) {
    if (nombre == null) {
      return Row(
        children: [
          Text('$letra ',
              style: AppTexto.minuscula.copyWith(fontWeight: FontWeight.w700)),
          const Text('—', style: AppTexto.minuscula),
        ],
      );
    }
    final color = colorChipEntrenador(nombre);
    return Row(
      children: [
        Text('$letra ',
            style: AppTexto.minuscula.copyWith(fontWeight: FontWeight.w700)),
        Expanded(
          child: Container(
            padding:
                const EdgeInsets.symmetric(horizontal: AppEspacio.xs, vertical: 1),
            decoration: BoxDecoration(
              color: color.withValues(alpha: 0.15),
              borderRadius: BorderRadius.circular(AppRadio.circular),
            ),
            child: Text(
              nombre.split(' ').first,
              style: AppTexto.minuscula.copyWith(color: color, fontWeight: FontWeight.w700),
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ),
      ],
    );
  }

  Widget _celda(
      BuildContext context, int dia, int diasEnMes, DateTime hoy) {
    if (dia < 1 || dia > diasEnMes) {
      // F3-21: alto MÍNIMO, no fijo (con el texto del sistema
      // grande la celda de 64 px fijos desbordaba).
      return ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 64),
        child: const SizedBox.shrink(),
      );
    }
    final fecha = DateTime(_mes.year, _mes.month, dia);
    final esHoy = fecha.year == hoy.year &&
        fecha.month == hoy.month &&
        fecha.day == hoy.day;
    final domingo = fecha.weekday == 7;
    final pasado = _esDiaPasado(fecha);
    final iso = isoFechaTurno(fecha);
    final conExcepcion = _excepciones.containsKey(iso);
    final manana = domingo
        ? null
        : programadoEn(
            fecha: fecha,
            franja: 'manana',
            patron: _patron,
            excepciones: _excepciones);
    final tarde = domingo || fecha.weekday == 6
        ? null
        : programadoEn(
            fecha: fecha,
            franja: 'tarde',
            patron: _patron,
            excepciones: _excepciones);
    return Padding(
      padding: const EdgeInsets.all(2),
      child: Material(
        color: esHoy
            ? AppColores.naranja.withValues(alpha: 0.12)
            : Theme.of(context).cardColor,
        borderRadius: BorderRadius.circular(AppRadio.md),
        child: InkWell(
          borderRadius: BorderRadius.circular(AppRadio.md),
          onTap: domingo ? null : () => _editarDia(fecha),
          child: Container(
            constraints: const BoxConstraints(minHeight: 64),
            padding: const EdgeInsets.all(AppEspacio.xs),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(AppRadio.md),
              border: Border.all(
                color: esHoy
                    ? AppColores.naranja
                    : Theme.of(context).dividerColor,
              ),
            ),
            // DES-TU-08 (aprobada por Jc 2026-11-21): el día
            // pasado ya no se apaga entero con opacidad —
            // solo su número va en color secundario (abajo);
            // las marcas y los nombres se leen completos.
            child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Text('$dia',
                          style: AppTexto.metadato.copyWith(
                              // DES-TU-08: el día pasado se
                              // marca SOLO en su número (color
                              // secundario), sin opacidad.
                              color: esHoy
                                  ? AppColores.naranja
                                  : pasado
                                      ? AppColores.textoSecundario(
                                          context)
                                      : null,
                              fontWeight: FontWeight.w700)),
                      const Spacer(),
                      // 1.25 T81: la marca de lo REAL en
                      // los días pasados (verde: abrieron
                      // todos los programados; ámbar:
                      // abrió otro o faltó un programado;
                      // rojo: nadie abrió).
                      if (pasado && !domingo)
                        Builder(builder: (context) {
                          final marca = marcaRealDiaCalendario(
                            // 1.39 (Argón M5-14): por franja.
                            programadosPorFranja: {
                              if (manana != null) 'manana': manana,
                              if (tarde != null) 'tarde': tarde,
                            },
                            aperturasDia:
                                _aperturasPorDia[iso] ?? const [],
                          );
                          if (marca == null) {
                            return const SizedBox.shrink();
                          }
                          // F2B-22: «parcial» tiene su PROPIO
                          // color (info) — antes compartía el de
                          // «distinto» y la leyenda ni lo nombraba.
                          final color = switch (marca) {
                            'abrio' => AppColores.exito,
                            'distinto' => AppColores.alerta,
                            'parcial' => AppColores.info,
                            _ => AppColores.error,
                          };
                          return Container(
                            width: 8,
                            height: 8,
                            margin: const EdgeInsets.only(
                                right: AppEspacio.xs),
                            decoration: BoxDecoration(
                              color: color,
                              shape: BoxShape.circle,
                            ),
                          );
                        }),
                      if (conExcepcion)
                        Container(
                          width: 7,
                          height: 7,
                          decoration: const BoxDecoration(
                            color: AppColores.alerta,
                            shape: BoxShape.circle,
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 2),
                  if (domingo)
                    const Text('Cerrado',
                        style: AppTexto.minuscula)
                  else ...[
                    _chipTurno('M', manana),
                    const SizedBox(height: 2),
                    if (fecha.weekday != 6) _chipTurno('T', tarde),
                  ],
                ],
              ),
          ),
        ),
      ),
    );
  }
}
