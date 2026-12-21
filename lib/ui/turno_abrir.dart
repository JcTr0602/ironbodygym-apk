/// F9 (1.20): abrir turno pudiendo marcar suplencia — si
/// hoy cubres a otro entrenador, su nombre viaja con la
/// apertura y se ve en el hub («Gabriel cubre a Duany»).
/// Sin otros entrenadores configurados, abre directo.
library;

import 'dart:convert';

import 'package:flutter/material.dart';

import '../app_log.dart';
import '../auth.dart';
import '../errores_sync.dart';
import '../localdb.dart';
import '../tiempo.dart';
import '../turno_service.dart';
import 'componentes.dart';

/// 1.36 H-B3 (136-785): el nombre visible de un usuario
/// para la suplencia: el `nombre` si trae algo, si no el
/// `username` (con nombre '' el ?? de antes NO caía al
/// username y el entrenador desaparecía de la lista).
/// PURO.
String nombreVisibleSuplente(Map<String, dynamic> m) {
  final nombre = '${m['nombre'] ?? ''}'.trim();
  if (nombre.isNotEmpty) return nombre;
  return '${m['username'] ?? ''}'.trim();
}

/// Un suplente posible (P-GES-59): la identidad es su
/// telegram_id; el nombre es solo lo que se pinta (y lo que
/// el modelo de datos guarda como `cubre_a` / excepción).
typedef SuplenteTurno = ({int tid, String nombre});

/// P-GES-59, PURO: normaliza la lista de suplentes
/// deduplicando por TELEGRAM_ID, nunca por nombre: dos
/// entrenadores que se llaman igual son dos personas y
/// ambos quedan; el mismo telegram_id repetido en el meta
/// cuenta una sola vez (gana la primera forma del nombre).
/// Orden alfabético por nombre para pintar.
List<SuplenteTurno> normalizarSuplentesPorTelegram(
    List<SuplenteTurno> crudos) {
  final vistos = <int>{};
  final out = <SuplenteTurno>[];
  for (final s in crudos) {
    final nombre = s.nombre.trim();
    if (nombre.isEmpty) continue;
    if (vistos.add(s.tid)) out.add((tid: s.tid, nombre: nombre));
  }
  out.sort((a, b) => a.nombre.toLowerCase().compareTo(b.nombre.toLowerCase()));
  return out;
}

/// 20×20 T4 · S10 m014a-01 (decisión de Jc, divergente
/// de la recomendada): la última lista de suplentes leída
/// BIEN en este proceso — la caché con la que la apertura
/// puede salir si la lectura fresca falla, marcando el
/// turno como no verificado. Sin caché (proceso recién
/// abierto y primera lectura fallida) no hay con qué
/// abrir: manda el bloqueo de SL-11.
List<SuplenteTurno>? _suplentesCacheProceso;
bool _suplentesDesdeCache = false;

/// ¿La última lista entregada por [otrosEntrenadores]
/// vino de la caché del proceso (la lectura fresca
/// falló)? Lo lee la apertura para marcar el turno.
bool get suplentesDesdeCache => _suplentesDesdeCache;

/// La marca LOCAL de un turno abierto sin verificar la
/// suplencia (meta, no sincroniza: es constancia de este
/// teléfono, como la marca de nacimiento offline de una
/// conversión).
Future<void> marcarTurnoNoVerificado(String turnoId) =>
    LocalDb.instance.setMeta(
        'turno_no_verificado:$turnoId', isoHabana(ahoraHabana()));

/// ¿Este turno se abrió con la suplencia sin verificar?
Future<bool> turnoMarcadoNoVerificado(String turnoId) async {
  final v =
      await LocalDb.instance.getMeta('turno_no_verificado:$turnoId');
  return v != null && v.isNotEmpty;
}

/// Los demás entrenadores (meta usuarios_apk), sin el
/// propio, identificados por telegram_id (P-GES-59).
/// Vacío si no hay nadie más configurado.
/// Con [permitirCache] (solo la apertura, por la
/// decisión de Jc en S10 m014a-01), una lectura fallida
/// devuelve la última lista buena del proceso en vez de
/// lanzar, y [suplentesDesdeCache] lo declara.
Future<List<SuplenteTurno>> otrosEntrenadores(
    {bool permitirCache = false}) async {
  try {
    final lista = await _otrosEntrenadoresFresco();
    _suplentesCacheProceso = lista;
    _suplentesDesdeCache = false;
    return lista;
  } catch (e) {
    final cache = _suplentesCacheProceso;
    if (permitirCache && cache != null) {
      _suplentesDesdeCache = true;
      AppLog.aviso(
          'turno_abrir', 'otros_entrenadores_desde_cache',
          d: '$e');
      return cache;
    }
    rethrow;
  }
}

Future<List<SuplenteTurno>> _otrosEntrenadoresFresco() async {
  final yo = AuthService().telegramId;
  final crudos = <SuplenteTurno>[];
  try {
    final raw = await LocalDb.instance.getMeta('usuarios_apk');
    if (raw != null && raw.isNotEmpty) {
      for (final u in jsonDecode(raw) as List) {
        final m = Map<String, dynamic>.from(u as Map);
        final tid = LocalDb.normalizarTelegramId(m['telegram_id']);
        final nombre = nombreVisibleSuplente(m);
        // FIN-26 de Argón (1.20): la suplencia es entre
        // entrenadores — fuera el dueño/admin (rol de la lista)
        // y los usuarios bloqueados en la APK.
        // 1.50 (A9d-22): por el predicado ÚNICO
        // (usuarioApkExcluidoDeTurnos).
        if (usuarioApkExcluidoDeTurnos(m)) continue;
        if (tid != null && nombre.isNotEmpty && tid != yo) {
          crudos.add((tid: tid, nombre: nombre));
        }
      }
    }
  } catch (e) {
    // SL-11 (G12-5): la suplencia NO se pierde en silencio.
    // Antes el fallo se tragaba (solo bitácora) y la lista
    // vacía hacía abrir el turno «normal», sin preguntar ni
    // avisar: el «cubre a…» desaparecía. Ahora la lectura
    // fallida LANZA un error limpio y quien abre (Home, hub)
    // lo muestra amable SIN abrir el turno.
    AppLog.aviso('turno_abrir', 'otros_entrenadores_fallo', d: '$e');
    throw StateError(
        'No se pudo comprobar a quién podrías cubrir hoy. '
        'El turno no se abrió; inténtalo de nuevo.');
  }
  return normalizarSuplentesPorTelegram(crudos);
}

/// Nombres de los demás entrenadores, derivados de
/// [otrosEntrenadores] (P-GES-59: la identidad manda por
/// telegram_id; si dos entrenadores se llaman igual, el
/// nombre aparece dos veces — no se fusionan).
Future<List<String>> nombresOtrosEntrenadores() async {
  final otros = await otrosEntrenadores();
  return [for (final s in otros) s.nombre];
}

/// Selector «¿a quién cubres hoy?». Devuelve (cancelado,
/// elegido): elegido null = turno propio, sin cubrir a
/// nadie.
/// 1.50 (A9d-26): el selector trabaja con el REGISTRO
/// (nombre, telegram_id) de [otrosEntrenadores], no con la
/// lista de nombres aplanada: dos entrenadores tocayos son
/// dos opciones distinguibles por identidad hasta el
/// servicio. Al servicio viaja el nombre del registro
/// elegido (compatibilidad: la marca `cubre_a` guardada y
/// sincronizada sigue siendo el nombre, como hasta hoy).
Future<(bool, SuplenteTurno?)> elegirCubreA(
    BuildContext context, List<SuplenteTurno> otros) async {
  final elegido = await showDialog<int>(
    context: context,
    builder: (ctx) => SimpleDialog(
      title: const Text('¿A quién cubres hoy?'),
      children: [
        // 1.36 H-C2 (136-786): lista acotada con scroll —
        // con muchos entrenadores el diálogo no crece sin
        // límite.
        ConstrainedBox(
          constraints: const BoxConstraints(maxHeight: 420),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                SimpleDialogOption(
                  onPressed: () => Navigator.pop(ctx, -1),
                  child: const Text('A nadie — es mi turno'),
                ),
                for (var i = 0; i < otros.length; i++)
                  SimpleDialogOption(
                    onPressed: () => Navigator.pop(ctx, i),
                    child: Text('Cubro a ${otros[i].nombre}'),
                  ),
              ],
            ),
          ),
        ),
      ],
    ),
  );
  if (elegido == null) return (true, null);
  if (elegido < 0) return (false, null);
  return (false, otros[elegido]);
}

/// Abre el turno preguntando antes por la suplencia (si
/// hay a quién cubrir). Devuelve false si se canceló.
/// SL-11 (G12-5): si la lectura de entrenadores FALLA, la
/// excepción sube al llamador (Home/hub la muestran amable)
/// y el turno NO se abre: nunca un «normal» fingido.
/// 20×20 T4 · S10 m014a-01 (decisión de Jc, divergente):
/// con la última lista buena del proceso SÍ se abre — el
/// que abre lo confirma sabiendo que la lista no se pudo
/// comprobar, y el turno queda MARCADO como no verificado
/// (marca local en meta; el hub la enseña en «Mi turno»).
/// Sin lista en caché, manda SL-11 como siempre.
Future<bool> abrirTurnoConSuplente(BuildContext context) async {
  // 1.50 (A9d-26): registros (nombre, tid), no nombres
  // aplanados — la elección es por identidad.
  final otros = await otrosEntrenadores(permitirCache: true);
  // 1.36 H-C2 (136-786): el contexto se comprueba tras
  // CADA await, no solo tras el primero.
  if (!context.mounted) return false;
  final desdeCache = suplentesDesdeCache;
  if (desdeCache) {
    final okDegradado = await DialogoApp.confirmar(
      context,
      titulo: 'Abrir sin comprobar la suplencia',
      mensaje: 'No se pudo comprobar la lista de '
          'entrenadores. El turno se puede abrir con la '
          'última lista conocida de este teléfono y '
          'quedará marcado como NO verificado.',
      aceptar: 'Abrir así',
      cancelar: 'Ahora no',
      icono: Icons.warning_amber_rounded,
    );
    if (okDegradado != true || !context.mounted) return false;
  }
  final String turnoId;
  if (otros.isEmpty) {
    turnoId = await TurnoService.instance.abrirTurno();
  } else {
    final (cancelado, elegido) = await elegirCubreA(context, otros);
    if (cancelado || !context.mounted) return false;
    turnoId = await TurnoService.instance
        .abrirTurno(cubreA: elegido?.nombre);
  }
  if (desdeCache) {
    await marcarTurnoNoVerificado(turnoId);
  }
  return true;
}

/// Marca (o cambia) a quién cubre el turno ya abierto.
Future<void> marcarCubreA(BuildContext context) async {
  // SL-11 (G12-5): misma regla al remarcar — si la lectura
  // falla se avisa y no se toca la marca, en silencio no.
  // 1.50 (A9d-26): registros (nombre, tid), no nombres
  // aplanados — la elección es por identidad.
  final List<SuplenteTurno> otros;
  try {
    otros = await otrosEntrenadores();
  } catch (e) {
    if (context.mounted) {
      mostrarSnack(context,
          'No se pudo marcar la suplencia: ${mensajeErrorAmable(e)}',
          significado: SignificadoChip.error);
    }
    return;
  }
  // 1.39 (Argón M5-11): tras este await también hay guarda
  // de contexto (la había solo tras el diálogo).
  if (!context.mounted) return;
  if (otros.isEmpty) {
    if (context.mounted) {
      mostrarSnack(
          context, 'No hay otros entrenadores configurados.');
    }
    return;
  }
  final (cancelado, elegido) = await elegirCubreA(context, otros);
  final cubreA = elegido?.nombre;
  // 136-786: tras el diálogo, el contexto sigue vivo o
  // no se actúa.
  if (cancelado || !context.mounted) return;
  // 1.39 (Argón M5-11): remarcar toca el turno ABIERTO por
  // su id — abrirTurno() con el reloj de ahora abría la
  // franja siguiente (remarcar a las 12:50 creaba un turno
  // de tarde) y con cubreA null no hacía nada (la marca no
  // se podía quitar). Sin turno abierto no hay nada que
  // remarcar: no se crea ninguno.
  final actual = await TurnoService.instance.turnoActual();
  if (actual == null) return;
  await TurnoService.instance
      .actualizarCubreA('${actual['turno_id']}', cubreA);
}
