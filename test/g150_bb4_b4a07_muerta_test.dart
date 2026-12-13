/// 1.50 (B4a-07) — MUERTA con evidencia: la duplicación
/// del aviso de recarga fallida en Listas (ítem interno
/// «Datos desactualizados…» + banner fijo «No se pudo
/// recargar: se muestran los datos anteriores», ambos con
/// «Reintentar») ya la resolvió A10-07·f en esta misma
/// línea: el banner fijo se retiró y queda UN solo aviso,
/// el de dentro de la lista (y el EstadoVacio de la
/// pestaña vacía). Este test de criterio fija ese estado:
/// si alguien repone el banner, salta.
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('listas.dart: un solo aviso de recarga fallida', () {
    final s = File('lib/ui/listas.dart').readAsStringSync();
    expect('Datos desactualizados:'.allMatches(s).length, 1,
        reason: 'solo el ítem interno de la lista');
    expect(s.contains('se muestran los datos anteriores'), isFalse,
        reason: 'el banner fijo duplicado no existe (A10-07·f)');
    expect(s.contains('No se pudo cargar esta lista'), isTrue,
        reason: 'la pestaña vacía conserva su propio aviso');
  });
}
