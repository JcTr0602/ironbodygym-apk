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

/// 1.36 H-B3 (136-785): la lista de suplentes sale
/// normalizada (recortada), sin duplicados por nombre
/// normalizado y ordenada alfabéticamente — antes salía
/// en orden de lectura, con duplicados si el meta los
/// traía. PURO.
List<String> normalizarListaSuplentes(List<String> crudos) {
  final vistos = <String>{};
  final out = <String>[];
  for (final c in crudos) {
    final n = c.trim();
    if (n.isEmpty) continue;
    if (vistos.add(n.toLowerCase())) out.add(n);
  }
  out.sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
  return out;
}

/// Nombres de los demás entrenadores (meta usuarios_apk),
/// sin el propio. Vacío si no hay nadie más configurado.
Future<List<String>> nombresOtrosEntrenadores() async {
  final yo = AuthService().telegramId;
  final nombres = <String>[];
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
        final rol = '${m['rol'] ?? ''}'.trim().toLowerCase();
        if (rol == 'owner' ||
            rol == 'dueno' ||
            rol == 'dueño' ||
            rol == 'admin') {
          continue;
        }
        if (m['bloqueado'] == true) continue;
        if (tid != null && nombre.isNotEmpty && tid != yo) {
          nombres.add(nombre);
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
  return normalizarListaSuplentes(nombres);
}

/// Selector «¿a quién cubres hoy?». Devuelve (cancelado,
/// nombre): nombre null = turno propio, sin cubrir a nadie.
Future<(bool, String?)> elegirCubreA(
    BuildContext context, List<String> nombres) async {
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
                for (var i = 0; i < nombres.length; i++)
                  SimpleDialogOption(
                    onPressed: () => Navigator.pop(ctx, i),
                    child: Text('Cubro a ${nombres[i]}'),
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
  return (false, nombres[elegido]);
}

/// Abre el turno preguntando antes por la suplencia (si
/// hay a quién cubrir). Devuelve false si se canceló.
/// SL-11 (G12-5): si la lectura de entrenadores FALLA, la
/// excepción sube al llamador (Home/hub la muestran amable)
/// y el turno NO se abre: nunca un «normal» fingido.
Future<bool> abrirTurnoConSuplente(BuildContext context) async {
  final nombres = await nombresOtrosEntrenadores();
  // 1.36 H-C2 (136-786): el contexto se comprueba tras
  // CADA await, no solo tras el primero.
  if (!context.mounted) return false;
  if (nombres.isEmpty) {
    await TurnoService.instance.abrirTurno();
    return true;
  }
  final (cancelado, cubreA) = await elegirCubreA(context, nombres);
  if (cancelado || !context.mounted) return false;
  await TurnoService.instance.abrirTurno(cubreA: cubreA);
  return true;
}

/// Marca (o cambia) a quién cubre el turno ya abierto.
Future<void> marcarCubreA(BuildContext context) async {
  // SL-11 (G12-5): misma regla al remarcar — si la lectura
  // falla se avisa y no se toca la marca, en silencio no.
  final List<String> nombres;
  try {
    nombres = await nombresOtrosEntrenadores();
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
  if (nombres.isEmpty) {
    if (context.mounted) {
      mostrarSnack(
          context, 'No hay otros entrenadores configurados.');
    }
    return;
  }
  final (cancelado, cubreA) = await elegirCubreA(context, nombres);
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
