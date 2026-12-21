// 20×20 T5 · Grupo 3 (cierre-de-mes) — M09 C-01/C-02 se
// prueban sobre el modelo puro; el resto se fija con pines
// de fuente, el estilo de la casa (ver g20x20_t5_g1).
// Decisión del grupo: «Aplicar todo el endurecimiento:
// deshacer en la confirmación, fuente nombrada en cada
// importe y revalidación antes de cerrar».
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/cierre_mes.dart';

String _src(String ruta) => File(ruta).readAsStringSync();

PasoCierreMes _paso({
  bool verificado = false,
  bool noVerificable = false,
  bool esManual = false,
}) =>
    PasoCierreMes(
      id: 'x',
      titulo: 'X',
      detalle: 'd',
      verificado: verificado,
      esManual: esManual,
      noVerificable: noVerificable,
    );

void main() {
  group('M09 C-01 · listo exige pasos y todos verificados', () {
    test('la lista vacía NO es listo', () {
      const e = EstadoCierreMes(pref: '2026-11', pasos: [], cerradoEn: null);
      expect(e.listo, isFalse);
    });

    test('con pasos y todos verificados, listo', () {
      final e = EstadoCierreMes(
          pref: '2026-11',
          pasos: [_paso(verificado: true), _paso(verificado: true)],
          cerradoEn: null);
      expect(e.listo, isTrue);
    });

    test('un paso sin verificar basta para no listo', () {
      final e = EstadoCierreMes(
          pref: '2026-11',
          pasos: [_paso(verificado: true), _paso()],
          cerradoEn: null);
      expect(e.listo, isFalse);
    });
  });

  group('M09 C-02 · noVerificable manda sobre verificado', () {
    test('el paso contradictorio se pinta no verificable, no verde', () {
      final p = _paso(verificado: true, noVerificable: true);
      expect(p.estadoPaso, EstadoPasoCierre.noVerificable);
    });

    test('el verificado limpio sigue verde', () {
      expect(_paso(verificado: true).estadoPaso,
          EstadoPasoCierre.verificado);
    });

    test('el no verificable limpio sigue no verificable', () {
      expect(_paso(noVerificable: true).estadoPaso,
          EstadoPasoCierre.noVerificable);
    });
  });

  group('M09 C-03/C-04/C-05 · confirmación con deshacer, huella y revalidación',
      () {
    final c = _src('lib/cierre_mes.dart');
    final ui = _src('lib/ui/cierre_mes.dart');

    test('C-03: existe desconfirmar y la UI lo ofrece', () {
      expect(c.contains('Future<void> desconfirmarPasoCierreMes'), isTrue);
      expect(c.contains("manuales.remove(pasoId);"), isTrue);
      expect(ui.contains("label: const Text('Deshacer confirmación')"),
          isTrue);
      expect(ui.contains('_desconfirmarManual(paso)'), isTrue);
    });

    test('C-04: la huella se guarda al confirmar y se revalida al evaluar',
        () {
      expect(c.contains('Future<String> huellaDatosNominaMes'), isTrue);
      expect(c.contains("manuales['nomina_huella'] = huella;"), isTrue);
      expect(c.contains("manuales['nomina_huella'] is String"), isTrue);
      expect(c.contains("== manuales['nomina_huella']"), isTrue);
    });

    test('C-05: marcarMesCerrado revalida tras escribir y retira si falló',
        () {
      expect(c.contains('final revalidado = await evaluarCierreMes(pref);'),
          isTrue);
      expect(c.contains("p.remove('cerradoEn');"), isTrue);
      expect(c.contains('cierre_revalidacion_fallo'), isTrue);
    });
  });

  group('M09 D-01/D-02/D-03 · el paso dice cuánto, de quién y por qué', () {
    final c = _src('lib/cierre_mes.dart');

    test('D-01: hay detalle propio para el bloqueo extra (sobre-entrega)',
        () {
      expect(c.contains('detalleBloqueoExtra'), isTrue);
      expect(c.contains("'Hay sobre-entrega sin explicar '"), isTrue);
    });

    test('D-02: los importes por moneda viajan a los bloqueos', () {
      expect(c.contains('arqueoImportes'), isTrue);
      expect(c.contains('entregaImportes'), isTrue);
      expect(c.contains('sobreEntregaImportes'), isTrue);
      expect(c.contains("'\$n: \$sufijoBloqueoPendiente (\${importes[n]})'"),
          isTrue);
    });

    test('D-03: sin personas el paso es no verificable con motivo', () {
      expect(c.contains('noVerificable: personas.isEmpty,'), isTrue);
      expect(
          c.contains(
              "'Sin datos de entrenadores para este mes: no se puede comprobar'"),
          isTrue);
      expect(c.contains(
          'noVerificable: sinTelegram.isNotEmpty || personas.isEmpty,'),
          isTrue);
    });
  });

  group('M09 A-01 · la excepción del barrido suma a fallidos', () {
    final a = _src('lib/cierre_automatico.dart');

    test('el catch de confirmarCierre añade el turno a fallidos', () {
      final i = a.indexOf("AppLog.error('cierre_automatico', 'cierre_fallo'");
      expect(i, greaterThan(0));
      final antes = a.substring(i - 200, i);
      expect(antes.contains('fallidos.add(turnoId);'), isTrue);
    });
  });
}
