/// DES-TU (1.38, auditoría de diseño de la zona TUR):
/// correcciones de las reglas de Jc implementadas en esta
/// zona. Tests de costura sobre la fuente (patrón de la
/// casa, como ui136_10): fijan que la corrección sigue
/// aplicada y no vuelve en silencio.
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

String _src(String p) => File(p).readAsStringSync();

void main() {
  test('DES-TU-01 · el patrón se llama como su puerta', () {
    final s = _src('lib/ui/horario_turnos.dart');
    expect(s.contains("'Entrenadores por turno'"), isFalse,
        reason: 'el nombre viejo no dice lo que la pantalla es');
    // 1.49 (A7b-05): sin el context de la firma vieja; la
    // grafía de la casa admite el espacio tras el
    // paréntesis, así que el conteo lo tolera.
    expect(
        RegExp(r"appBarIron\(\s*'Patrón semanal'\)")
                .allMatches(s)
                .length +
            "'Patrón semanal',".allMatches(s).length,
        greaterThanOrEqualTo(2),
        reason: 'dueño y no-dueño ven el mismo nombre');
    final hub = _src('lib/ui/turnos_hub.dart');
    expect(hub.contains("'Patrón semanal'"), isTrue,
        reason: 'la puerta del hub usa ese mismo nombre');
  });

  test('DES-TU-02 · Mi Turno sin vencimientos no pinta la tarjeta en cero',
      () {
    final s = _src('lib/ui/mi_turno.dart');
    expect(s.contains('if (_vencimientos.isNotEmpty)'), isTrue);
    expect(s.contains('Nada por vencer en 7 días.'), isFalse);
    expect(s.contains('Mis vencimientos (\${_vencimientos.length})'),
        isTrue,
        reason: 'con vencimientos, la tarjeta sigue completa');
  });

  test('DES-TU-03 · Recordatorios sin secciones en cero', () {
    final s = _src('lib/ui/recordatorios.dart');
    expect(s.contains("const Text('Nada vence hoy.'"), isFalse);
    expect(
        s.contains("const Text('Aún no hay recordatorios configurados.'"),
        isFalse);
    expect(s.contains('if (_debidos.isNotEmpty)'), isTrue);
    expect(s.contains('if (_configs.isNotEmpty)'), isTrue);
  });

  test('DES-TU-04 · Bandeja: atendido sin opacidad ni triple check', () {
    final s = _src('lib/ui/bandeja_whatsapp.dart');
    expect(s.contains('opacity: atendido ? 0.55'), isFalse,
        reason: 'la opacidad dejaba el texto ilegible');
    expect(s.contains("Text('✓ Atendido'"), isFalse);
    expect(s.contains("Text('Atendido'"), isTrue,
        reason: 'el estado se sigue diciendo, una vez');
  });

  test('DES-TU-05 · Hub: pendiente en cero no aparece', () {
    final s = _src('lib/ui/hub_turnos.dart');
    expect(s.contains("Text('Nada pendiente.'"), isFalse);
    expect(s.contains('p.cup > 0 || p.usd > 0'), isTrue,
        reason: 'las filas de entrenadores en cero se filtran');
  });
}
