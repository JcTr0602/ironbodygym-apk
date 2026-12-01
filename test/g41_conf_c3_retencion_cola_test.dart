/// G41 (AUD-CONFIRMACIONES C3): nombrar la retención en
/// la cola. Una op retenida por la ventana de Deshacer
/// (15 s) se mostraba «Pendiente» y «Se subirá cuando haya
/// conexión» — falso dos veces: no le falta conexión, le
/// falta que venza su ventana, y sale sola.
///
/// Contrato: opRetenidaPorVencer solo es cierta para una
/// 'pendiente' con vencimiento dentro del próximo minuto;
/// etiquetaOpConRetencion la nombra «Sale en unos
/// segundos» y conserva la etiqueta de siempre para todo
/// lo demás (incluida la pausa del candado, +6 h).
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/cola.dart';

void main() {
  final ahora = DateTime(2026, 11, 30, 16, 0, 0);
  String iso(DateTime d) => d.toIso8601String();

  group('C3 · opRetenidaPorVencer', () {
    test('la retención del cobro (15 s) cuenta', () {
      expect(
          opRetenidaPorVencer('pendiente',
              iso(ahora.add(const Duration(seconds: 15))),
              ahora: ahora),
          isTrue);
    });

    test('la pausa del candado (+6 h) no cuenta', () {
      expect(
          opRetenidaPorVencer('pendiente',
              iso(ahora.add(const Duration(hours: 6))),
              ahora: ahora),
          isFalse);
    });

    test('una retención ya vencida no cuenta (ya es reclamable)',
        () {
      expect(
          opRetenidaPorVencer('pendiente',
              iso(ahora.subtract(const Duration(seconds: 1))),
              ahora: ahora),
          isFalse);
    });

    test('solo el estado pendiente puede estar retenido así', () {
      final vence = iso(ahora.add(const Duration(seconds: 15)));
      expect(opRetenidaPorVencer('error', vence, ahora: ahora),
          isFalse);
      expect(opRetenidaPorVencer('enviada', vence, ahora: ahora),
          isFalse);
    });

    test('sin sello o ilegible no cuenta', () {
      expect(opRetenidaPorVencer('pendiente', null, ahora: ahora),
          isFalse);
      expect(opRetenidaPorVencer('pendiente', '', ahora: ahora),
          isFalse);
      expect(
          opRetenidaPorVencer('pendiente', 'basura', ahora: ahora),
          isFalse);
    });
  });

  group('C3 · etiquetaOpConRetencion', () {
    test('la retenida se nombra por su ventana', () {
      expect(
          etiquetaOpConRetencion('pendiente',
              proximoReintentoIso:
                  iso(ahora.add(const Duration(seconds: 15))),
              ahora: ahora),
          'Sale en unos segundos');
    });

    test('el resto conserva la etiqueta de siempre', () {
      expect(
          etiquetaOpConRetencion('pendiente',
              proximoReintentoIso: null, ahora: ahora),
          'Pendiente');
      expect(
          etiquetaOpConRetencion('pendiente',
              proximoReintentoIso:
                  iso(ahora.add(const Duration(hours: 6))),
              ahora: ahora),
          'Pendiente');
      expect(
          etiquetaOpConRetencion('enviada',
              proximoReintentoIso: null, ahora: ahora),
          'Confirmación pendiente');
      expect(
          etiquetaOpConRetencion('error',
              proximoReintentoIso: null, ahora: ahora),
          'Falló');
    });
  });
}
