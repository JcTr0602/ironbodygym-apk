/// 1.23 (B3 Paso 2, diseño de Argón): el bloque «Necesita tu
/// atención» del Panel del dueño como FUNCIÓN PURA.
///
/// Antes, las 13 filas se armaban inline en el State de
/// admin.dart, mezcladas con la navegación: imposible probar el
/// orden, los textos y la regla de «primario» sin montar la
/// pantalla entera. Aquí la foto del estado entra por
/// [FotoAtencion] y sale la lista de [PendienteAtencionDato]
/// con un [DestinoAtencion] por fila; admin.dart solo mapea
/// destino → acción (navegar o reintentar la bandeja).
library;

import 'package:flutter/material.dart';

import '../negocio.dart';
import '../plus_reportes.dart';
import '../sync.dart';
import 'diseno.dart';
import 'panel_dueno_swr.dart';

/// A dónde lleva tocar una fila de atención (o qué reintenta).
enum DestinoAtencion {
  reservas,
  reportes,
  reintentarReportes,
  arqueo,
  vencimientos,
  cierre,
  incidencias,
  diagnostico,
  suplementos,
  premios,
  reintentarVales,
}

/// Una fila del bloque de atención, ya redactada y sin acción:
/// la acción la resuelve el panel según [destino].
class PendienteAtencionDato {
  final DestinoAtencion destino;
  final IconData icono;
  final Color tinte;
  final String titulo;
  final String detalle;
  final String boton;
  final bool primario;

  /// Gravedad para ordenar la bandeja (1.25 T35; escala
  /// completa de T97): 0 = bloqueante (sync roto o bandeja
  /// sin cargar: nada de lo demás se puede dar por bueno),
  /// 1 = dinero detenido / decisión, 2 = vence hoy,
  /// 3 = informativo. Antes de T35 el orden era el de
  /// construcción y un error de sync quedaba tras el
  /// «+N más» sin señal.
  final int gravedad;

  const PendienteAtencionDato({
    required this.destino,
    required this.icono,
    required this.tinte,
    required this.titulo,
    required this.detalle,
    required this.boton,
    required this.primario,
    this.gravedad = 1,
  });

  PendienteAtencionDato conPrimario(bool v) =>
      PendienteAtencionDato(
        destino: destino,
        icono: icono,
        tinte: tinte,
        titulo: titulo,
        detalle: detalle,
        boton: boton,
        primario: v,
        gravedad: gravedad,
      );
}

/// La foto del estado del panel que alimenta el bloque.
class FotoAtencion {
  final BandejaSwr<ReportePlus> reportes;
  final List<Map<String, dynamic>> reservasSolicitadas;
  final Map<String, String> nombreSupl;
  final List<Map<String, dynamic>> pendienteEntrenadores;
  final List<String> sinReporteAyer;
  final List<String> sinReporteHoy;
  final int incidenciasPend;
  final String? syncError;
  final List<Map<String, dynamic>> stockCritico;

  /// 1.25 T97: nombres de los clientes que vencen HOY
  /// (sin Casa): la fila «vence hoy» de la bandeja única.
  final List<String> vencenHoyNombres;

  /// 1.28 (M5-B2): vales de Premios esperando la
  /// decisión PERSONAL del dueño, contados sin entrar a
  /// Premios. 0 con [valesSinCargar] en true NO es «no
  /// hay vales»: es «no se pudo saber» (la fila de sin
  /// cargar lo dice, con la disciplina de siempre).
  final int valesPorAprobar;
  final bool valesSinCargar;

  /// P-GES-51 (1.48): estado OBLIGATORIO por fuente — una
  /// lista vacía solo afirma «sin casos» si su fuente cargó.
  /// Quien arma la foto declara si la fuente de reservas /
  /// de incidencias quedó SIN CARGAR; con la bandera, la
  /// bandeja pinta su fila «sin cargar» (gravedad 0) en vez
  /// de un silencio que parece «no hay nada».
  final bool reservasSinCargar;
  final bool incidenciasSinCargar;

  const FotoAtencion({
    required this.reportes,
    required this.reservasSolicitadas,
    required this.nombreSupl,
    required this.pendienteEntrenadores,
    required this.sinReporteAyer,
    required this.sinReporteHoy,
    required this.incidenciasPend,
    required this.syncError,
    required this.stockCritico,
    this.vencenHoyNombres = const [],
    this.valesPorAprobar = 0,
    this.valesSinCargar = false,
    this.reservasSinCargar = false,
    this.incidenciasSinCargar = false,
  });
}

/// Deriva las filas de atención, ordenadas por gravedad
/// (1.25 T35: bloqueantes de sync primero; dentro de cada
/// nivel, el orden de construcción). Las reglas (incluidas
/// las de Argón para el SWR: «sin cargar» se mide por el
/// sello, jamás se afirma «todo en orden» sobre un fallo)
/// viven aquí y solo aquí.
List<PendienteAtencionDato> pendientesAtencion(FotoAtencion f) {
  final pendientes = <PendienteAtencionDato>[];

  // Solicitudes de reserva de suplementos (bandeja FIFO; la
  // primera manda el detalle). P-GES-51 (1.48): se nombran
  // como lo que son — una SOLICITUD simple de 24 h que se
  // paga al recoger; fuera el «por confirmar» (nadie del
  // equipo «confirma» la reserva: el invitado la paga al
  // recogerla o vence a las 24 h).
  if (f.reservasSolicitadas.isNotEmpty) {
    final n = f.reservasSolicitadas.length;
    final r = f.reservasSolicitadas.first;
    final nombreSupl = f.nombreSupl['${r['suplemento_id']}'] ?? 'Suplemento';
    var detalle = '$nombreSupl ×${(r['cantidad'] as num?)?.toInt() ?? 1}'
        ' · Solicitud de 24 h · se paga al recoger';
    final exp = r['expira_en'] as String?;
    if (exp != null && exp.isNotEmpty) {
      detalle += ' · vence ${fmtFecha(exp)}';
    }
    pendientes.add(PendienteAtencionDato(
      destino: DestinoAtencion.reservas,
      icono: Icons.inventory_2_rounded,
      tinte: AppColores.naranja,
      titulo: n == 1
          ? '1 solicitud de reserva'
          : '$n solicitudes de reserva',
      detalle: detalle,
      boton: 'Revisar',
      // Botón lleno solo si es la primera fila que lo merece
      // (la normalización del final conserva un solo primario).
      primario: true,
    ));
  }

  // P-GES-51: la fuente de reservas no cargó — se declara,
  // jamás se finge un «sin reservas» sobre un vacío no
  // verificado.
  if (f.reservasSinCargar) {
    pendientes.add(const PendienteAtencionDato(
      destino: DestinoAtencion.reservas,
      icono: Icons.cloud_off_rounded,
      tinte: AppColores.error,
      titulo: 'Solicitudes de reserva sin cargar',
      detalle: 'No se pudo consultar la bandeja de reservas',
      boton: 'Revisar',
      primario: false,
      gravedad: 0,
    ));
  }

  // G2 (v1.7.0): reportes de pago App Plus por confirmar. Solo
  // aparece con pendientes CONOCIDOS. 1.23 (B3): con caché de
  // un éxito anterior, un fallo de red ya no la hace
  // desaparecer: se pinta con la nota «Sin red · datos de…».
  if (f.reportes.datos.isNotEmpty) {
    final n = f.reportes.datos.length;
    final r = f.reportes.datos.first;
    // P-GES-51: el total en juego de la bandeja, visible en
    // la fila (no solo el monto del primer reporte).
    final totalReportes =
        f.reportes.datos.fold<double>(0, (s, x) => s + x.monto);
    // 20×20 T2 · S01-218: el «Total en juego» abre el
    // detalle (es la cifra decisiva de la bandeja), no
    // cierra la cadena tras nombre, monto y referencia.
    var detalle = 'Total en juego: '
        '${fmtMonto(totalReportes)} CUP · ${r.nombre} · '
        '${fmtMonto(r.monto)} CUP · ref. ${r.referencia}';
    if (f.reportes.notaSinRed.isNotEmpty) {
      detalle += ' · ${f.reportes.notaSinRed}';
    }
    pendientes.add(PendienteAtencionDato(
      destino: DestinoAtencion.reportes,
      icono: Icons.star_rounded,
      tinte: AppColores.naranja,
      titulo: n == 1
          ? '1 reporte App Plus por confirmar'
          : '$n reportes App Plus por confirmar',
      detalle: detalle,
      boton: 'Revisar',
      primario: false,
    ));
  }

  // B3: fallo de red sin caché en la bandeja del Plus.
  if (f.reportes.sinCargar) {
    pendientes.add(const PendienteAtencionDato(
      destino: DestinoAtencion.reintentarReportes,
      icono: Icons.cloud_off_rounded,
      tinte: AppColores.error,
      titulo: 'Reportes App Plus sin cargar',
      detalle: 'Sin conexión para consultar la bandeja',
      boton: 'Reintentar',
      primario: false,
      gravedad: 0,
    ));
  }

  // B3: vacío del Plus confirmado sin revalidar.
  if (f.reportes.vacioSinRevalidar) {
    pendientes.add(PendienteAtencionDato(
      destino: DestinoAtencion.reintentarReportes,
      icono: Icons.cloud_off_rounded,
      tinte: AppColores.alerta,
      titulo: 'Reportes App Plus sin revalidar',
      detalle: f.reportes.notaSinRed,
      boton: 'Reintentar',
      primario: false,
      // F2E-31: la misma incertidumbre (no se pudo
      // revalidar) lleva la misma gravedad que su hermana
      // «sin cargar» de esta misma bandeja.
      gravedad: 0,
    ));
  }

  // 1.28 (M5-B2): vales de Premios por aprobar — decisión
  // personal del dueño (gravedad 1, con el dinero
  // detenido): se ven SIN entrar a Premios.
  if (f.valesPorAprobar > 0) {
    final n = f.valesPorAprobar;
    pendientes.add(PendienteAtencionDato(
      destino: DestinoAtencion.premios,
      icono: Icons.emoji_events_rounded,
      tinte: AppColores.naranja,
      titulo:
          n == 1 ? '1 vale por aprobar' : '$n vales por aprobar',
      detalle: 'Premios: días gratis esperando tu decisión',
      boton: 'Revisar',
      primario: false,
    ));
  }

  // M5-B2: la bandeja de Premios no se pudo consultar —
  // se declara sin cargar (gravedad 0, como las demás
  // bandejas), jamás un silencio que parezca «sin
  // vales».
  if (f.valesSinCargar) {
    pendientes.add(const PendienteAtencionDato(
      destino: DestinoAtencion.reintentarVales,
      icono: Icons.cloud_off_rounded,
      tinte: AppColores.error,
      titulo: 'Vales de Premios sin cargar',
      detalle: 'Sin conexión para consultar la bandeja',
      boton: 'Reintentar',
      primario: false,
      gravedad: 0,
    ));
  }

  // Efectivo por liquidar (pendiente a entregar, por entrenador).
  // corr139-dinero nº9 (G10-07): acumular SOLO saldos positivos
  // POR MONEDA, como ya hace la principal tras M1-01 — con el
  // fold con signo, el adelanto de un entrenador (−500) ocultaba
  // el efectivo de otro (+400) y la alerta desaparecía; y un
  // entrenador que solo debe USD nunca disparaba la fila.
  double positivos(String clave) => f.pendienteEntrenadores.fold<double>(
      0,
      (s, e) =>
          s + (((e[clave] as num?)?.toDouble() ?? 0) > 0
              ? (e[clave] as num).toDouble()
              : 0));
  final pendTotal = positivos('total');
  final pendTotalUsd = positivos('total_usd');
  if (pendTotal > 0 || pendTotalUsd > 0) {
    final conPendiente = [
      for (final t in f.pendienteEntrenadores)
        if (((t['total'] as num?)?.toDouble() ?? 0) > 0 ||
            ((t['total_usd'] as num?)?.toDouble() ?? 0) > 0)
          t,
    ];
    // 1.39 (Hydrogen H1-04, confirmado en adjudicación): el
    // detalle nombra CADA moneda que el entrenador debe —
    // la fila también se dispara solo por USD (nº 9) y la
    // línea se componía solo con t['total']: un entrenador
    // que debía únicamente USD salía como «Gabriel $0».
    String lineaPendiente(Map<String, dynamic> t) {
      final cup = (t['total'] as num?)?.toDouble() ?? 0;
      final usd = (t['total_usd'] as num?)?.toDouble() ?? 0;
      final partes = <String>[
                if (cup > 0) '${fmtMonto(cup)} CUP',
        if (usd > 0) '${fmtMonto(usd)} USD',
      ];
      return '${t['nombre']} ${partes.join(' + ')}';
    }

    final detalle = [
          for (final t in conPendiente.take(2)) lineaPendiente(t),
        ].join(' · ') +
        (conPendiente.length > 2 ? ' · …' : '') +
        // 20×20 T3 · S01-217: el detalle CIERRA con los
        // totales por moneda (ya calculados arriba y hasta
        // hoy descartados) y la nota del dueño va en llano,
        // sin la jerga «(CAMPO-15)».
        ' · Total: ${<String>[
          if (pendTotal > 0) '${fmtMonto(pendTotal)} CUP',
          if (pendTotalUsd > 0) '${fmtMonto(pendTotalUsd)} USD',
        ].join(' + ')}'
        // P-GES-51: el efectivo que cobró el propio dueño
        // NO entra en «pendiente a entregar»: no se
        // liquida a sí mismo.
        ' · El dueño no se liquida a sí mismo';
    pendientes.add(PendienteAtencionDato(
      destino: DestinoAtencion.arqueo,
      icono: Icons.payments_rounded,
      tinte: AppColores.alerta,
      titulo: 'Efectivo por liquidar',
      detalle: detalle,
      boton: 'Arqueo',
      primario: false,
    ));
  }

  // 1.25 T97: clientes que vencen HOY — la bandeja única
  // los enseña en su nivel propio (2), entre el dinero
  // detenido y lo informativo; el destino es la bandeja
  // de avisos, donde se les escribe o se les cobra.
  if (f.vencenHoyNombres.isNotEmpty) {
    final n = f.vencenHoyNombres.length;
    pendientes.add(PendienteAtencionDato(
      destino: DestinoAtencion.vencimientos,
      icono: Icons.event_busy_rounded,
      tinte: AppColores.alerta,
      titulo: n == 1 ? '1 cliente vence hoy' : '$n clientes vencen hoy',
      detalle: n == 1
          ? f.vencenHoyNombres.first
          : '${f.vencenHoyNombres.first} y ${n - 1} más',
      boton: 'Avisar',
      primario: false,
      gravedad: 2,
    ));
  }

  // Cierre de caja pendiente: ayer ya es exigible completo;
  // hoy solo tras el cierre + gracia (regla de turnosSinReporte).
  if (f.sinReporteAyer.isNotEmpty) {
    pendientes.add(PendienteAtencionDato(
      destino: DestinoAtencion.cierre,
      icono: Icons.task_alt_rounded,
      tinte: AppColores.info,
      titulo: 'Cierre de caja pendiente',
      detalle: 'Ayer · turno ${f.sinReporteAyer.join(' y ')}',
      boton: 'Cerrar',
      primario: false,
    ));
  }
  if (f.sinReporteHoy.isNotEmpty) {
    pendientes.add(PendienteAtencionDato(
      destino: DestinoAtencion.cierre,
      icono: Icons.task_alt_rounded,
      tinte: AppColores.info,
      titulo: 'Sin reporte de caja',
      detalle: 'Hoy · turno ${f.sinReporteHoy.join(' y ')}',
      boton: 'Cerrar',
      primario: false,
    ));
  }

  // Incidencias de sync por revisar (aprobar/descartar, solo dueño).
  if (f.incidenciasPend > 0) {
    pendientes.add(PendienteAtencionDato(
      destino: DestinoAtencion.incidencias,
      icono: Icons.sync_problem_rounded,
      tinte: AppColores.error,
      titulo: f.incidenciasPend == 1
          ? '1 incidencia de sync por revisar'
          : '${f.incidenciasPend} incidencias de sync por revisar',
      detalle: 'Operaciones rechazadas o en revisión',
      boton: 'Revisar',
      primario: false,
      gravedad: 0,
    ));
  }

  // P-GES-51: la fuente de incidencias no cargó — un 0 no
  // verificado no se pinta como «sin incidencias».
  if (f.incidenciasSinCargar) {
    pendientes.add(const PendienteAtencionDato(
      destino: DestinoAtencion.incidencias,
      icono: Icons.cloud_off_rounded,
      tinte: AppColores.error,
      titulo: 'Incidencias de sync sin cargar',
      detalle: 'No se pudo consultar el espejo de incidencias',
      boton: 'Revisar',
      primario: false,
      gravedad: 0,
    ));
  }

  // Error de sincronización (último error, en lenguaje común).
  if (f.syncError != null && f.syncError!.isNotEmpty) {
    pendientes.add(PendienteAtencionDato(
      destino: DestinoAtencion.diagnostico,
      icono: Icons.error_outline_rounded,
      tinte: AppColores.error,
      titulo: 'Problema de sincronización',
      detalle: errorSyncLegible(f.syncError!),
      boton: 'Ver',
      primario: false,
      gravedad: 0,
    ));
  }

  // Stock crítico (mismo criterio que el chip de Suplementos).
  if (f.stockCritico.isNotEmpty) {
    final s = f.stockCritico.first;
    final stock = (s['stock'] as num?)?.toInt() ?? 0;
    pendientes.add(PendienteAtencionDato(
      destino: DestinoAtencion.suplementos,
      icono: Icons.warning_amber_rounded,
      tinte: AppColores.alerta,
      titulo: 'Stock crítico',
      detalle: f.stockCritico.length == 1
          ? '${s['nombre']} · queda $stock'
          : '${f.stockCritico.length} productos bajo el mínimo · '
              '${s['nombre']} queda $stock',
      boton: 'Ver',
      primario: false,
      gravedad: 3,
    ));
  }

  // 1.25 T35: orden por GRAVEDAD (estable: dentro de cada
  // nivel manda el orden de construcción de arriba) y un
  // solo «primario»: el primero que lo merecía en el orden
  // final conserva el botón lleno; los demás lo pierden.
  final indexada = [
    for (var i = 0; i < pendientes.length; i++) (i, pendientes[i]),
  ]..sort((a, b) {
      final g = a.$2.gravedad.compareTo(b.$2.gravedad);
      return g != 0 ? g : a.$1.compareTo(b.$1);
    });
  // F2E-31 (resto): el botón lleno sigue a la gravedad —
  // tras ordenar, la primaria es la PRIMERA fila (la más
  // grave), no una fija de construcción que puede quedar
  // bajo filas bloqueantes.
  final res = <PendienteAtencionDato>[];
  for (var i = 0; i < indexada.length; i++) {
    res.add(indexada[i].$2.conPrimario(i == 0));
  }
  return res;
}
