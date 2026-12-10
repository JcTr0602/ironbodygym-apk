/// P-GES-12 (1.48): batería de pruebas del mapeo canónico
/// único del estado de sync (tabla de precedencia cerrada).
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/estado_sync.dart';

FotoEstadoSync foto({
  bool faseError = false,
  bool faseEnCurso = false,
  bool? enLinea = true,
  int pendientes = 0,
  int fueraColaFallos = 0,
  int fueraColaRutinarios = 0,
  bool fueraColaSinLeer = false,
  bool? hayNovedades = false,
  bool hayAvisoPersistido = false,
  bool huboSyncBuena = true,
}) =>
    (
      faseError: faseError,
      faseEnCurso: faseEnCurso,
      enLinea: enLinea,
      pendientes: pendientes,
      fueraColaFallos: fueraColaFallos,
      fueraColaRutinarios: fueraColaRutinarios,
      fueraColaSinLeer: fueraColaSinLeer,
      hayNovedades: hayNovedades,
      hayAvisoPersistido: hayAvisoPersistido,
      huboSyncBuena: huboSyncBuena,
    );

void main() {
  group('P-GES-12 · precedencia cerrada', () {
    test('el error vivo manda sobre todo', () {
      final r = mapearEstadoSync(
          foto(faseError: true, pendientes: 3, enLinea: false));
      expect(r.estado, EstadoSyncCanonico.errorVivo);
      expect(r.esError, isTrue);
    });

    test('en curso manda sobre sin conexión', () {
      final r = mapearEstadoSync(foto(faseEnCurso: true, enLinea: false));
      expect(r.estado, EstadoSyncCanonico.enCurso);
    });

    test('sin conexión manda sobre por subir', () {
      final r = mapearEstadoSync(foto(enLinea: false, pendientes: 2));
      expect(r.estado, EstadoSyncCanonico.sinConexion);
    });

    test('lo rutinario fuera de cola suma a «por subir»', () {
      final r = mapearEstadoSync(foto(fueraColaRutinarios: 2));
      expect(r.estado, EstadoSyncCanonico.porSubir);
      expect(r.palabra, '2 por subir');
    });

    test('los fallos fuera de cola no son «al día»', () {
      final r = mapearEstadoSync(foto(fueraColaFallos: 1));
      expect(r.estado, EstadoSyncCanonico.fueraColaFallos);
      expect(r.palabra, '1 por atender');
    });

    test('el conteo fuera de cola sin leer es sin verificar', () {
      final r = mapearEstadoSync(foto(fueraColaSinLeer: true));
      expect(r.estado, EstadoSyncCanonico.sinVerificar);
    });

    test('las novedades mandan sobre el aviso persistido', () {
      final r =
          mapearEstadoSync(foto(hayNovedades: true, hayAvisoPersistido: true));
      expect(r.estado, EstadoSyncCanonico.novedades);
    });

    test(
        'el aviso persistido es error y manda sobre el '
        'sin verificar', () {
      final r =
          mapearEstadoSync(foto(hayNovedades: null, hayAvisoPersistido: true));
      expect(r.estado, EstadoSyncCanonico.avisoPersistido);
      expect(r.esError, isTrue);
    });

    test('novedades sin leer: sin verificar, jamás al día', () {
      final r = mapearEstadoSync(foto(hayNovedades: null));
      expect(r.estado, EstadoSyncCanonico.sinVerificar);
    });

    test('nunca sincronizado: sin verificar, jamás al día', () {
      final r = mapearEstadoSync(foto(huboSyncBuena: false));
      expect(r.estado, EstadoSyncCanonico.sinVerificar);
    });

    test('«Al día» solo con sincronización comprobada', () {
      final r = mapearEstadoSync(foto());
      expect(r.estado, EstadoSyncCanonico.alDia);
      expect(r.palabra, 'Al día');
      // Cada neutro roto por separado tumba el verde:
      expect(mapearEstadoSync(foto(enLinea: null)).estado,
          EstadoSyncCanonico.alDia,
          reason: 'la línea sin leer no tumba el al día si lo '
              'demás está comprobado y no hay nada pendiente');
      expect(mapearEstadoSync(foto(pendientes: 1)).estado,
          isNot(EstadoSyncCanonico.alDia));
    });
  });

  group('P-GES-12 · desglose de pendientes', () {
    test('tres estados separados que no se suman', () {
      final d = desglosePendientesSync(
        pendientesCola: 2,
        enviadasSinConfirmar: 3,
        fallosFueraCola: 1,
        rutinariosFueraCola: 4,
      );
      expect(d.porSubir, 6);
      expect(d.esperandoConfirmacion, 3);
      expect(d.porAtender, 1);
      expect(textoDesglosePendientesSync(d),
          '6 por subir · 3 esperando confirmación · 1 por atender');
    });

    test('el desglose vacío no inventa filas', () {
      final d = desglosePendientesSync(
        pendientesCola: 0,
        enviadasSinConfirmar: 0,
        fallosFueraCola: 0,
        rutinariosFueraCola: 0,
      );
      expect(textoDesglosePendientesSync(d), 'Nada pendiente');
    });
  });
}
