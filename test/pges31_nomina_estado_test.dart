/// P-GES-31 (1.48 · B03-P15/P16): la derivación ÚNICA del
/// estado de nómina por entrenador y sus rótulos — el chip
/// siempre dice el estado (también «Abierta») y el neto se
/// rotula según ese estado, nunca «PAGADO» a secas de una
/// liquidación que solo vive en la cola del teléfono.
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/componentes.dart';
import 'package:ironbody_gym/ui/nomina.dart';

void main() {
  group('P-GES-31 · derivarEstadoNominaMes', () {
    test('sin liquidar es abierta, diga lo que digan el resto', () {
      expect(
        derivarEstadoNominaMes(
            liquidada: false,
            pendienteSync: false,
            conAcuse: false,
            tieneFoto: false),
        EstadoNominaMes.abierta,
      );
    });

    test('liquidada solo en cola manda sobre acuse y foto', () {
      expect(
        derivarEstadoNominaMes(
            liquidada: true,
            pendienteSync: true,
            conAcuse: true,
            tieneFoto: true),
        EstadoNominaMes.liquidadaEnCola,
      );
    });

    test('liquidada sin foto legible es sinFoto', () {
      expect(
        derivarEstadoNominaMes(
            liquidada: true,
            pendienteSync: false,
            conAcuse: true,
            tieneFoto: false),
        EstadoNominaMes.sinFoto,
      );
    });

    test('liquidada con foto y sin acuse es faltaAcuse', () {
      expect(
        derivarEstadoNominaMes(
            liquidada: true,
            pendienteSync: false,
            conAcuse: false,
            tieneFoto: true),
        EstadoNominaMes.faltaAcuse,
      );
    });

    test('liquidada con foto y acuse es confirmada', () {
      expect(
        derivarEstadoNominaMes(
            liquidada: true,
            pendienteSync: false,
            conAcuse: true,
            tieneFoto: true),
        EstadoNominaMes.confirmada,
      );
    });
  });

  group('P-GES-31 · rótulos según estado', () {
    test('el chip siempre tiene palabra, también abierta', () {
      for (final e in EstadoNominaMes.values) {
        expect(rotuloChipEstadoNomina(e), isNotEmpty);
      }
      expect(rotuloChipEstadoNomina(EstadoNominaMes.abierta), 'Abierta');
    });

    test('el neto en cola NO se rotula PAGADO a secas', () {
      expect(rotuloNetoEstadoNomina(EstadoNominaMes.liquidadaEnCola),
          'NETO MARCADO COMO PAGADO');
      expect(rotuloNetoEstadoNomina(EstadoNominaMes.abierta), 'NETO A PAGAR');
      expect(rotuloNetoEstadoNomina(EstadoNominaMes.confirmada), 'NETO PAGADO');
    });

    test('solo la confirmada es éxito; la abierta es info', () {
      expect(significadoEstadoNomina(EstadoNominaMes.confirmada),
          SignificadoChip.exito);
      expect(significadoEstadoNomina(EstadoNominaMes.abierta),
          SignificadoChip.info);
      expect(significadoEstadoNomina(EstadoNominaMes.liquidadaEnCola),
          SignificadoChip.alerta);
    });
  });
}
