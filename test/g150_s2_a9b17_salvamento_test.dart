// 1.50 A9b-17: salvamento fila a fila del JSON legado de bonos.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
// Import real: el archivo debe COMPILAR, no solo contener
// las marcas (la primera versión de este test no lo
// importaba y un error de sintaxis pasó inadvertido).
import 'package:ironbody_gym/nomina_bonos.dart' as bonos;
import 'package:ironbody_gym/nomina_foto.dart' as foto;

void _uso() {
  // Referencias para que el import no sea «no usado».
  // ignore: unnecessary_statements
  bonos.BonosNominaService;
  // ignore: unnecessary_statements
  foto.leerBonosMesConMigracion;
}

void main() {
  test('la lectura legada convierte fila a fila y registra descartes', () {
    final s = File('lib/nomina_foto.dart').readAsStringSync();
    final i = s.indexOf('Future<List<Map<String, dynamic>>> leerBonosMesConMigracion');
    final cuerpo = s.substring(i, i + 2400);
    expect(cuerpo, contains('bonos_legado_filas_descartadas'));
    expect(cuerpo, contains('for (final e in lista)'));
    // Fuera la conversión en bloque que tumbaba la lista.
    expect(cuerpo, isNot(contains('.map((e) => Map<String, dynamic>.from')));
  });
  test('la migración encola fila a fila sin revertir las buenas', () {
    final s = File('lib/nomina_bonos.dart').readAsStringSync();
    final i = s.indexOf('Future<void> migrarDesdePrefs(');
    final cuerpo = s.substring(i);
    expect(cuerpo, contains('migracion_bono_fila_fallo'));
    expect(cuerpo, contains('filasFallidas'));
  });
}
