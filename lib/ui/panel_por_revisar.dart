/// 1.29 (Oleada 5, D-23) · «POR REVISAR»: la derivación
/// ÚNICA de ítems pendientes por módulo del Panel.
///
/// La queja de campo: los distintivos anunciaban
/// pendientes (Equipo 1, Control 2) pero al entrar no se
/// sabía QUÉ revisar — Equipo sumaba los turnos sin
/// reporte de hoy y de ayer sin decir día ni entrenador,
/// y el ítem de Equipo ni siquiera tenía puerta dentro
/// de su módulo. Aquí cada contador del Panel nace como
/// una LISTA de ítems con título, detalle y destino: el
/// distintivo es `ítems.length` POR CONSTRUCCIÓN (lo
/// calcula `modulosPanel` desde estas listas) y la
/// pantalla del módulo abre con la franja «POR REVISAR»
/// de exactamente esos ítems. Una sola derivación por
/// carga, compartida por distintivo y franja: pueden
/// rezagarse juntos un ciclo de sync, jamás divergir.
///
/// A10-14·m (aclaración): con DOS excepciones deliberadas
/// que viven en `modulosPanel` — el distintivo de Control
/// suma además el conteo de cambios por subir, y el de
/// Suplementos, el stock crítico, aunque sus franjas no
/// listen un ítem por cada uno.
///
/// Hermana de `pendientesAtencion`
/// (panel_dueno_atencion.dart, la bandeja raíz, que NO
/// se toca: puede agregar con otra granularidad, nunca
/// divergir en total) y de `modulosPanel`.
library;

import 'package:flutter/material.dart';

import '../negocio.dart' show fmtMonto;
import '../tiempo.dart' show hace;
import 'auditoria.dart' show descripcionOp;
import 'config_precios_bancarios.dart' show etiquetaMonto;
import 'diseno.dart';

/// Los seis módulos del Panel, en su orden de siempre.
enum ModuloPanel {
  caja,
  clientes,
  equipo,
  suplementos,
  configuracion,
  control,
}

/// A dónde lleva un ítem al tocarlo. Lo resuelve
/// admin.dart (como hace con DestinoAtencion).
enum DestinoPorRevisar {
  liquidacion,
  reportesPlus,
  valesPremios,
  cierreCaja,
  reservas,
  precios,
  incidenciasSync,

  /// 1.30 (Oleada D2, GEN-03): las transferencias por
  /// comprobar del módulo Caja — completa UI130-33 (la
  /// cuarta fuente del buzón) en el «Por revisar» del
  /// Panel: el mismo conteo espejo
  /// (`ConciliacionService.conteoPorComprobar()`).
  conciliaciones,

  /// 1.30 (Oleada D6, GEN-06): los cambios locales por
  /// subir del módulo Control — el número que el Panel
  /// solo enseñaba en la línea de estado pasa a ser un
  /// ítem con destino (la Cola), como manda GEN-06.
  colaSincronizacion,
}

/// Un pendiente concreto y accionable de un módulo:
/// qué es, de quién / desde cuándo, y a dónde ir.
class ItemPorRevisar {
  final ModuloPanel modulo;
  final DestinoPorRevisar destino;
  final IconData icono;
  final Color tinte;
  final String titulo;
  final String detalle;

  const ItemPorRevisar({
    required this.modulo,
    required this.destino,
    required this.icono,
    required this.tinte,
    required this.titulo,
    required this.detalle,
  });
}

/// La foto que alimenta la derivación: solo datos ya
/// cargados por el Panel (espejo local y bandejas SWR),
/// en registros ligeros. Los nombres de Equipo llegan
/// RESUELTOS por quien carga (cruce con el plan de
/// turnos); null = sin asignación, y el ítem enseña
/// solo el día — nunca un nombre inventado.
class FotoPendientesModulos {
  /// Caja: entrenadores con efectivo por entregar (> 0).
  final List<({String nombre, double total})> pendientesLiquidar;

  /// 1.30 (D2, GEN-03): Caja — transferencias por
  /// comprobar (conteo único, no lista: el ítem es uno
  /// solo con el conteo en su detalle, como la parte del
  /// buzón). Solo dueño: quien carga lo deja en 0 para
  /// el resto de roles.
  final int conciliacionesPorComprobar;

  /// Clientes: reportes de pago App Plus por confirmar.
  final List<({String nombre, double monto, String referencia})>
      reportes;

  /// Clientes: vales de Premios por aprobar.
  final List<({String nombre, int dias})> vales;

  /// Equipo: turnos sin reporte de caja de HOY, por
  /// turno ('mañana'/'tarde'), con el entrenador
  /// asignado si el plan lo resuelve.
  final List<({String turno, String? entrenador})> sinReporteHoy;

  /// Equipo: los de AYER, como fuente SEPARADA (la suma
  /// hoy+ayer era el defecto: destruía el día).
  final List<({String turno, String? entrenador})> sinReporteAyer;

  /// Suplementos: reservas en estado 'solicitada'.
  final List<({String suplemento, String cliente, int cantidad})>
      reservas;

  /// Configuración: claves de precio C6 sin fijar.
  final List<String> preciosSinFijar;

  /// Control: cambios locales por subir (la cola de
  /// operaciones pendientes). Lo alimenta quien carga
  /// desde el mismo conteo que ya enseñaba la línea de
  /// estado de Control (`countPendingOps`): ninguna
  /// lectura nueva.
  final int cambiosPorSubir;

  /// P-GES-51 (1.48): las cifras de esta fuente vienen
  /// sostenidas por foto/caché (no frescas): su fila lleva
  /// la marca «datos guardados (foto)» en el propio detalle.
  final bool reportesDeFoto;
  final bool reservasDeFoto;

  /// Control: filas pendientes del espejo
  /// incidencias_sync, con el cliente ya resuelto por
  /// quien carga (payload o padrón) cuando se pudo.
  final List<
      ({
        String tipo,
        String? cliente,
        String? dispositivo,
        DateTime? creadaEn
      })> incidencias;

  const FotoPendientesModulos({
    this.pendientesLiquidar = const [],
    this.conciliacionesPorComprobar = 0,
    this.reportes = const [],
    this.vales = const [],
    this.sinReporteHoy = const [],
    this.sinReporteAyer = const [],
    this.reservas = const [],
    this.preciosSinFijar = const [],
    this.cambiosPorSubir = 0,
    this.incidencias = const [],
    this.reportesDeFoto = false,
    this.reservasDeFoto = false,
  });
}

/// Etiquetas de las claves C6 que `clavesMontoConfig`
/// no cubre (su etiquetaMonto caería a la clave cruda).
const _etiquetasPrecioExtra = <String, String>{
  'mensualidad': 'Mensualidad en efectivo',
  'pago_semanal': 'Pago semanal',
  'pago_quincenal': 'Pago quincenal',
};

String _etiquetaPrecio(String clave) =>
    _etiquetasPrecioExtra[clave] ?? etiquetaMonto(clave);

/// PURO (D-23): los ítems por revisar de cada módulo
/// desde la foto. Devuelve SIEMPRE las seis claves
/// (listas vacías incluidas): el distintivo de un
/// módulo es la longitud de SU lista y la franja del
/// módulo pinta ESA lista.
Map<ModuloPanel, List<ItemPorRevisar>> pendientesPorModulo(
    FotoPendientesModulos foto) {
  final caja = <ItemPorRevisar>[
    for (final p in foto.pendientesLiquidar)
      ItemPorRevisar(
        modulo: ModuloPanel.caja,
        destino: DestinoPorRevisar.liquidacion,
        icono: Icons.handshake_rounded,
        tinte: AppColores.moduloCaja,
        titulo: 'Liquidar a ${p.nombre}',
        detalle: '${fmtMonto(p.total)} CUP por entregar',
      ),
    // 1.30 (D2, GEN-03): UN ítem con el conteo (la
    // bandeja de Conciliación es la lista; aquí basta la
    // señal, como en el buzón de Hoy).
    if (foto.conciliacionesPorComprobar > 0)
      ItemPorRevisar(
        modulo: ModuloPanel.caja,
        destino: DestinoPorRevisar.conciliaciones,
        icono: Icons.fact_check_rounded,
        tinte: AppColores.moduloCaja,
        titulo: 'Transferencias por comprobar',
        detalle: foto.conciliacionesPorComprobar == 1
            ? '1 transferencia esperando tu comprobación'
            : '${foto.conciliacionesPorComprobar} transferencias '
                'esperando tu comprobación',
      ),
  ];

  final clientes = <ItemPorRevisar>[
    for (final r in foto.reportes)
      ItemPorRevisar(
        modulo: ModuloPanel.clientes,
        destino: DestinoPorRevisar.reportesPlus,
        icono: Icons.star_rounded,
        tinte: AppColores.moduloClientes,
        titulo: 'Reporte Plus de ${r.nombre}',
        detalle: (r.referencia.isEmpty
                ? '${fmtMonto(r.monto)} CUP por confirmar'
                : '${fmtMonto(r.monto)} CUP por confirmar · '
                    'Ref: ${r.referencia}') +
            // P-GES-51: cifra sostenida por foto/caché =
            // marcada en la propia fila.
            (foto.reportesDeFoto ? ' · datos guardados (foto)' : ''),
      ),
    for (final v in foto.vales)
      ItemPorRevisar(
        modulo: ModuloPanel.clientes,
        destino: DestinoPorRevisar.valesPremios,
        icono: Icons.emoji_events_rounded,
        tinte: AppColores.moduloClientes,
        titulo: 'Vale de ${v.nombre}',
        detalle: v.dias == 1
            ? 'Premio de 1 día por aprobar'
            : 'Premio de ${v.dias} días por aprobar',
      ),
  ];

  ItemPorRevisar itemSinReporte(
      ({String turno, String? entrenador}) t, String dia) {
    return ItemPorRevisar(
      modulo: ModuloPanel.equipo,
      destino: DestinoPorRevisar.cierreCaja,
      icono: Icons.point_of_sale_rounded,
      tinte: AppColores.moduloEquipo,
      titulo: 'Turno de ${t.turno} sin reporte de caja',
      detalle: t.entrenador == null
          ? dia
          : '$dia · ${t.entrenador}',
    );
  }

  final equipo = <ItemPorRevisar>[
    for (final t in foto.sinReporteHoy) itemSinReporte(t, 'Hoy'),
    for (final t in foto.sinReporteAyer) itemSinReporte(t, 'Ayer'),
  ];

  final suplementos = <ItemPorRevisar>[
    for (final r in foto.reservas)
      ItemPorRevisar(
        modulo: ModuloPanel.suplementos,
        destino: DestinoPorRevisar.reservas,
        icono: Icons.inventory_2_rounded,
        tinte: AppColores.moduloSuplementos,
        titulo: 'Reserva de ${r.suplemento}',
        // P-GES-51: la reserva se nombra como solicitud de
        // 24 h que se paga al recoger (sin «por confirmar»),
        // y con su marca si la cifra viene de foto/caché.
        detalle: '${r.cliente} · ${r.cantidad} unidades · '
                'Solicitud de 24 h · se paga al recoger' +
            (foto.reservasDeFoto ? ' · datos guardados (foto)' : ''),
      ),
  ];

  final configuracion = <ItemPorRevisar>[
    for (final clave in foto.preciosSinFijar)
      ItemPorRevisar(
        modulo: ModuloPanel.configuracion,
        destino: DestinoPorRevisar.precios,
        icono: Icons.price_change_rounded,
        tinte: AppColores.moduloConfiguracion,
        // INV-RESTOS-G142 (N4): el Plus se nombra en el
        // aviso — «precio del Plus sin fijar» — en vez del
        // genérico; sin este precio el servidor no cotiza
        // (PLUS_NO_CONFIGURADO) y la app ya no lo enmascara
        // con un 1000 inventado.
        titulo: clave == 'precio_app_plus'
            ? 'Precio del Plus sin fijar'
            : 'Precio sin fijar',
        detalle: _etiquetaPrecio(clave),
      ),
  ];

  final control = <ItemPorRevisar>[
    // 1.30 (Oleada D6, GEN-06): UN ítem con el conteo
    // (la Cola es la lista; aquí basta la señal, como
    // las transferencias de GEN-03 en Caja).
    if (foto.cambiosPorSubir > 0)
      ItemPorRevisar(
        modulo: ModuloPanel.control,
        destino: DestinoPorRevisar.colaSincronizacion,
        icono: Icons.cloud_upload_rounded,
        tinte: AppColores.moduloControl,
        titulo: 'Cambios por subir',
        detalle: foto.cambiosPorSubir == 1
            ? '1 cambio esperando conexión'
            : '${foto.cambiosPorSubir} cambios '
                'esperando conexión',
      ),
    for (final inc in foto.incidencias)
      ItemPorRevisar(
        modulo: ModuloPanel.control,
        destino: DestinoPorRevisar.incidenciasSync,
        icono: Icons.sync_problem_rounded,
        tinte: AppColores.moduloControl,
        // La misma redacción que la lista de la pantalla
        // destino (descripcionOp sobre el tipo de la op).
        titulo: 'Operación rechazada: ${descripcionOp(inc.tipo)}',
        detalle: [
          if (inc.cliente != null && inc.cliente!.isNotEmpty)
            'Cliente: ${inc.cliente}',
          if (inc.dispositivo != null &&
              inc.dispositivo!.isNotEmpty)
            inc.dispositivo!,
          hace(inc.creadaEn),
        ].join(' · '),
      ),
  ];

  return {
    ModuloPanel.caja: caja,
    ModuloPanel.clientes: clientes,
    ModuloPanel.equipo: equipo,
    ModuloPanel.suplementos: suplementos,
    ModuloPanel.configuracion: configuracion,
    ModuloPanel.control: control,
  };
}
