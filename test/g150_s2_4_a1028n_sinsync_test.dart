// 1.50 S2-4 (A10-28·n): sin sello confirmado no hay
// «sincronizado»; el sello parcial avisa y no confirma.
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/auditoria_silenciosa.dart';

void main() {
  final ahora = DateTime(2026, 12, 13, 12);
  test('A10-28·n · veredictoSinSync sin ambigüedad de nulos', () {
    var v = veredictoSinSync(
        ultimoOk: null, ultimoParcial: null, ahora: ahora, umbralDias: 3);
    expect(v.estado, EstadoDetector.parcial);
    expect(v.casoSinSync, isFalse);
    expect(v.casoParcial, isFalse);
    v = veredictoSinSync(
        ultimoOk: '',
        ultimoParcial: '2026-12-13T10:00:00',
        ahora: ahora,
        umbralDias: 3);
    expect(v.estado, EstadoDetector.parcial);
    expect(v.casoParcial, isTrue);
    v = veredictoSinSync(
        ultimoOk: 'basura', ultimoParcial: null, ahora: ahora, umbralDias: 3);
    expect(v.estado, EstadoDetector.parcial);
    v = veredictoSinSync(
        ultimoOk: '2026-12-12T10:00:00',
        ultimoParcial: null,
        ahora: ahora,
        umbralDias: 3);
    expect(v.estado, EstadoDetector.ok);
    expect(v.casoSinSync, isFalse);
    v = veredictoSinSync(
        ultimoOk: '2026-12-01T10:00:00',
        ultimoParcial: null,
        ahora: ahora,
        umbralDias: 3);
    expect(v.estado, EstadoDetector.ok);
    expect(v.casoSinSync, isTrue);
  });
}
