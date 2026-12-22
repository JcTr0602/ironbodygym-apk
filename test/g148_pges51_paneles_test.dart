/// P-GES-51 (Gestión 1.48): panel de atención del dueño y
/// panel de módulos — ninguna bandeja finge: la reserva es
/// solicitud de 24 h que se paga al recoger, los totales en
/// juego se ven (con CAMPO-15 escrito), el «al día» exige
/// dato verificado y la cifra de foto lleva su marca.
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/plus_reportes.dart';
import 'package:ironbody_gym/ui/panel_dueno_atencion.dart';
import 'package:ironbody_gym/ui/panel_dueno_swr.dart';
import 'package:ironbody_gym/ui/panel_modulos.dart';
import 'package:ironbody_gym/ui/panel_por_revisar.dart';

ReportePlus _rep(String id, double monto) => ReportePlus(
      id: id,
      invitadoId: 'inv-$id',
      nombre: 'Inv $id',
      telefono: '51234567',
      monto: monto,
      referencia: 'REF$id',
      banco: '',
      movilOrigen: '',
      creadoEn: DateTime(2026, 12, 10),
      estado: 'pendiente',
    );

FotoAtencion _foto({
  List<Map<String, dynamic>> reservas = const [],
  BandejaSwr<ReportePlus>? reportes,
  List<Map<String, dynamic>> pendiente = const [],
  bool reservasSinCargar = false,
  bool incidenciasSinCargar = false,
}) =>
    FotoAtencion(
      reportes: reportes ?? BandejaSwr<ReportePlus>(),
      reservasSolicitadas: reservas,
      nombreSupl: const {'1': 'Proteína'},
      pendienteEntrenadores: pendiente,
      sinReporteAyer: const [],
      sinReporteHoy: const [],
      incidenciasPend: 0,
      syncError: null,
      stockCritico: const [],
      reservasSinCargar: reservasSinCargar,
      incidenciasSinCargar: incidenciasSinCargar,
    );

void main() {
  test('la reserva se nombra solicitud de 24 h que se paga al recoger, '
      'sin «por confirmar»', () {
    final filas = pendientesAtencion(_foto(reservas: [
      {'suplemento_id': 1, 'cantidad': 2},
    ]));
    final f = filas.singleWhere((x) => x.destino == DestinoAtencion.reservas);
    expect(f.titulo, contains('solicitud de reserva'));
    expect(f.titulo, isNot(contains('por confirmar')));
    expect(f.detalle, contains('Solicitud de 24 h'));
    expect(f.detalle, contains('se paga al recoger'));
  });

  test('los reportes enseñan el total en juego de la bandeja', () {
    final swr = BandejaSwr<ReportePlus>()
      ..exito([_rep('1', 3000), _rep('2', 1500)], DateTime(2026, 12, 10));
    final filas = pendientesAtencion(_foto(reportes: swr));
    final f = filas.singleWhere((x) => x.destino == DestinoAtencion.reportes);
    expect(f.detalle, contains('Total en juego'));
    expect(f.detalle, contains('4.500'));
  });

  test('el efectivo por liquidar nombra la guarda del dueño en llano', () {
    final filas = pendientesAtencion(_foto(pendiente: [
      {'nombre': 'Duany', 'total': 4000.0, 'total_usd': 0.0},
    ]));
    final f = filas.singleWhere((x) => x.destino == DestinoAtencion.arqueo);
    // 1.53 (20×20): el código interno CAMPO-15 salió del
    // texto al usuario; la guarda se nombra en llano.
    expect(f.detalle, contains('El dueño no se liquida a sí mismo'));
  });

  test('fuente sin cargar se declara; vacío verificado no pinta fila', () {
    final filas = pendientesAtencion(_foto(
      reservasSinCargar: true,
      incidenciasSinCargar: true,
    ));
    expect(
        filas.where((x) => x.titulo.contains('sin cargar')).length, 2);
    expect(pendientesAtencion(_foto()), isEmpty);
  });

  test('«Por revisar»: la reserva lleva su nombre de solicitud y la '
      'marca de foto cuando la cifra viene de caché', () {
    final items = pendientesPorModulo(const FotoPendientesModulos(
      reservas: [(suplemento: 'Proteína', cliente: 'Ana', cantidad: 1)],
      reservasDeFoto: true,
      reportes: [(nombre: 'Ana', monto: 3000.0, referencia: 'R1')],
      reportesDeFoto: true,
    ));
    final supl = items[ModuloPanel.suplementos]!.single;
    expect(supl.detalle, contains('Solicitud de 24 h'));
    expect(supl.detalle, contains('se paga al recoger'));
    expect(supl.detalle, contains('datos guardados (foto)'));
    final cli = items[ModuloPanel.clientes]!.single;
    expect(cli.detalle, contains('datos guardados (foto)'));
  });

  test('módulos: sin dato verificado no hay «al día»', () {
    final sinVerificar = modulosPanel(
      items: pendientesPorModulo(const FotoPendientesModulos()),
      pendCajaTotal: 0,
      cajaHoyTotal: 0,
      clientesActivos: 0,
      stockCritico: 0,
      pendientesSubir: 0,
      datosVerificados: false,
    );
    for (final m in sinVerificar) {
      expect(m.estado, isNot(contains('al día')),
          reason: 'el módulo ${m.titulo} afirmó «al día» sin dato');
    }
    final verificado = modulosPanel(
      items: pendientesPorModulo(const FotoPendientesModulos()),
      pendCajaTotal: 0,
      cajaHoyTotal: 0,
      clientesActivos: 0,
      stockCritico: 0,
      pendientesSubir: 0,
      // 1.53 (20×20): el default de datosVerificados pasó
      // a false (sin verificar salvo prueba); el caso
      // verificado lo pide explícito.
      datosVerificados: true,
    );
    expect(verificado[3].estado, 'Reservas y stock al día');
    // Y el distintivo suma exactamente lo que su franja lista.
    expect(verificado[3].badge, isNull);
  });
}
