// Tests v1.3.7 (Fase 2): lógica pura de Actividad reciente.
//
// Cubre:
// - B4: sinTildes (insensible a tildes/mayúsculas).
// - B2: pasaFiltroMonto (atajos y rango personalizado).
// - D2: textoComparativa (% positivo/negativo, previo 0).
// - 6.1: nómina N × 150 CUP.
// - 1.19: telefonoPreferido (movil con espacios cae a telefono).
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/actividad.dart';

void main() {
  group('B4 sinTildes', () {
    test('quita tildes minúsculas', () {
      expect(sinTildes('José María'), 'Jose Maria');
    });

    test('quita tildes mayúsculas y ñ', () {
      expect(sinTildes('NIÑO ÁÉÍÓÚ'), 'NINO AEIOU');
    });

    test('deja intacto lo demás', () {
      expect(sinTildes('abc 123'), 'abc 123');
    });

    test('mapeo 1:1 (no desplaza índices)', () {
      const t = 'áéíóú';
      final n = sinTildes(t);
      expect(n.length, t.length);
      expect(n, 'aeiou');
    });
  });

  group('B2 pasaFiltroMonto', () {
    test('todo pasa siempre', () {
      expect(pasaFiltroMonto(0, 'todo', null, null), isTrue);
      expect(pasaFiltroMonto(99999, 'todo', null, null), isTrue);
    });

    test('atajos >500, >1000, >5000', () {
      expect(pasaFiltroMonto(600, 'm500', null, null), isTrue);
      expect(pasaFiltroMonto(500, 'm500', null, null), isFalse);
      expect(pasaFiltroMonto(1500, 'm1000', null, null), isTrue);
      expect(pasaFiltroMonto(1000, 'm1000', null, null), isFalse);
      expect(pasaFiltroMonto(6000, 'm5000', null, null), isTrue);
      expect(pasaFiltroMonto(5000, 'm5000', null, null), isFalse);
    });

    test('rango personalizado', () {
      expect(pasaFiltroMonto(750, 'rango', 500, 1000), isTrue);
      expect(pasaFiltroMonto(400, 'rango', 500, 1000), isFalse);
      expect(pasaFiltroMonto(1200, 'rango', 500, 1000), isFalse);
      // Solo mínimo.
      expect(pasaFiltroMonto(2000, 'rango', 500, null), isTrue);
      expect(pasaFiltroMonto(400, 'rango', 500, null), isFalse);
      // Solo máximo.
      expect(pasaFiltroMonto(400, 'rango', null, 500), isTrue);
      expect(pasaFiltroMonto(600, 'rango', null, 500), isFalse);
    });
  });

  group('D2 textoComparativa', () {
    test('positivo con flecha arriba', () {
      final r = textoComparativa(1150, 1000, 'ayer');
      expect(r.$1, '↑ +15% vs ayer');
      expect(r.$2, isTrue);
    });

    test('negativo con flecha abajo', () {
      final r = textoComparativa(920, 1000, 'ayer');
      expect(r.$1, '↓ -8% vs ayer');
      expect(r.$2, isFalse);
    });

    // F2F-06 (102-12): sin base no hay comparativa que
    // pintar: cadena vacía (antes «— vs ayer» se pintaba
    // como si comparara algo) y 0 % no es subida.
    test('previo 0: sin comparativa (evita ÷0)', () {
      final r = textoComparativa(500, 0, 'ayer');
      expect(r.$1, '');
      expect(r.$2, isNull);
    });

    test('cero vs cero: sin comparativa', () {
      final r = textoComparativa(0, 0, 'mes anterior');
      expect(r.$1, '');
    });

    test('sin cambio: flecha neutra, sin éxito', () {
      final r = textoComparativa(1000, 1000, 'ayer');
      expect(r.$1, '→ 0% vs ayer');
      expect(r.$2, isNull);
    });
  });

  group('6.1 nómina', () {
    test('N × 150 CUP', () {
      const pagoPorCliente = 150.0;
      expect(69 * pagoPorCliente, 10350.0);
      expect(0 * pagoPorCliente, 0.0);
    });
  });

  group('P2#2 esActividadPropia', () {
    test('op local en cola es propia aunque no traiga actor', () {
      expect(
          esActividadPropia({'_en_cola': true, 'actor': ''}),
          isTrue);
    });

    test('actor igual al de la sesión es propio', () {
      expect(
          esActividadPropia({'actor': 'Duany'},
              miActor: 'Duany'),
          isTrue);
    });

    test('actor con sufijo (APK) y distinta capitalización es propio',
        () {
      expect(
          esActividadPropia({'actor': 'Duany (APK)'},
              miActor: 'duany'),
          isTrue);
    });

    test('actor distinto no es propio', () {
      expect(
          esActividadPropia({'actor': 'Gabriel'},
              miActor: 'Duany'),
          isFalse);
    });

    test('actor vacío en item del servidor no se acredita (fail-closed)',
        () {
      expect(
          esActividadPropia({'actor': ''}, miActor: 'Duany'),
          isFalse);
    });

    test('sin actor de sesión, un nombre ajeno no se acredita', () {
      expect(esActividadPropia({'actor': 'Duany'}), isFalse);
    });
  });

  group('1.18 nombreDeDetalleActividad', () {
    test('extrae el nombre antes del guion largo', () {
      expect(
          nombreDeDetalleActividad(
              'Helen Guevara — 2000 CUP (mensual, vía APK)'),
          'Helen Guevara');
    });

    test('acepta tildes y apóstrofe', () {
      expect(
          nombreDeDetalleActividad(
              "José D'Angelo — 1500 CUP (mensual, vía APK)"),
          "José D'Angelo");
    });

    test('una sola palabra no es nombre', () {
      expect(nombreDeDetalleActividad('Duany — apertura turno'),
          isNull);
    });

    test('con dígitos no es nombre', () {
      expect(nombreDeDetalleActividad('Cliente 123 — pago'), isNull);
    });

    test('sin guion no hay nombre', () {
      expect(nombreDeDetalleActividad('Pago mensual'), isNull);
    });

    test('vacío no es nombre', () {
      expect(nombreDeDetalleActividad(''), isNull);
    });

    test('extrae nombre en inscripción Cuenta a la Casa y con punto/guion',
        () {
      // 5ta pasada (A3).
      expect(
          nombreDeDetalleActividad(
              'Ma. del Carmen Pérez-López — Cuenta a la Casa, sin cobro (vía APK)'),
          'Ma. del Carmen Pérez-López');
    });
  });

  group('1.19 telefonoPreferido', () {
    // 1.32 (S-2): telefonoPreferido delega en la regla única
    // telefonoEfectivoWa: devuelve la forma wa.me validada
    // ('53' + 8) en vez del crudo preferido.
    test('movil con solo espacios cae a telefono', () {
      expect(telefonoPreferido({'movil': ' ', 'telefono': '58123456'}),
          '5358123456');
    });

    test('movil vacío cae a telefono', () {
      expect(telefonoPreferido({'movil': '', 'telefono': '58123456'}),
          '5358123456');
    });

    test('movil presente gana y se recorta', () {
      expect(
          telefonoPreferido(
              {'movil': ' 50998877 ', 'telefono': '58123456'}),
          '5350998877');
    });

    test('sin movil ni telefono devuelve vacío', () {
      expect(telefonoPreferido({}), '');
    });
  });
}
