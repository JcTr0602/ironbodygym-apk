/// Gestión 1.39 · adjudicación Hydrogen H1-04 (CONFIRMADO):
/// la fila «Efectivo por liquidar» de la bandeja del dueño
/// se disparaba también por el pendiente en USD (desde el
/// nº 9 de dinero), pero el detalle de cada entrenador se
/// componía SOLO con t['total'] (CUP): un entrenador que
/// debía únicamente USD salía como «Gabriel $0» — la alerta
/// decía que había dinero por liquidar y la línea enseñaba
/// cero.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/invitados.dart' as invitados_svc;
import 'package:ironbody_gym/plus_reportes.dart';
import 'package:ironbody_gym/ui/panel_dueno_atencion.dart';
import 'package:ironbody_gym/ui/panel_dueno_swr.dart';

void main() {
  final sello = DateTime(2026, 11, 24, 9, 0);

  FotoAtencion foto(List<Map<String, dynamic>> pend) {
    return FotoAtencion(
      solicitudes: BandejaSwr<invitados_svc.InvitadoResumen>()
        ..exito(const [], sello),
      reportes: BandejaSwr<ReportePlus>()..exito(const [], sello),
      reservasSolicitadas: const [],
      nombreSupl: const {},
      pendienteEntrenadores: pend,
      sinReporteAyer: const [],
      sinReporteHoy: const [],
      incidenciasPend: 0,
      syncError: null,
      stockCritico: const [],
    );
  }

  PendienteAtencionDato filaArqueo(List<Map<String, dynamic>> pend) =>
      pendientesAtencion(foto(pend))
          .firstWhere((f) => f.destino == DestinoAtencion.arqueo);

  test('H1-04: entrenador que solo debe USD no sale «\$0»', () {
    final fila = filaArqueo([
      {'nombre': 'Gabriel', 'total': 0, 'total_usd': 25},
    ]);
    expect(fila.detalle, contains('Gabriel'));
    expect(fila.detalle, contains('25 USD'),
        reason: 'el importe en USD se nombra con su moneda');
    expect(fila.detalle, isNot(contains('\$0')),
        reason: 'nada de enseñar cero en la moneda que no debe');
  });

  test('H1-04: con ambas monedas, el detalle trae las dos', () {
    final fila = filaArqueo([
      {'nombre': 'Duany', 'total': 1500, 'total_usd': 10},
    ]);
    expect(fila.detalle, contains('\$1.500'));
    expect(fila.detalle, contains('10 USD'));
  });

  test('H1-04: solo CUP conserva el formato de siempre', () {
    final fila = filaArqueo([
      {'nombre': 'Duany', 'total': 2000, 'total_usd': 0},
    ]);
    expect(fila.detalle, 'Duany \$2.000');
  });
}
