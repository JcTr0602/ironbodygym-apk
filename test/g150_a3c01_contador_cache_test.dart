/// 1.50 · A3c-01: contador incremental de bytes de la caché
/// de fotos — `_descargarRed` ya no paga el listado + stat()
/// de todo el directorio tras cada descarga: el LRU solo
/// corre al cruzar el umbral de 200 MB (o con total
/// desconocido, cuando hay que escanear para saberlo).
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/fotos.dart';

void main() {
  group('A3c-01 · ContadorBytesCacheFotos', () {
    const max = FotoCache.maxBytes;

    test('sin total conocido, la primera descarga pide escaneo', () {
      final c = ContadorBytesCacheFotos();
      expect(c.total, isNull);
      expect(c.registrarDescarga(1024, max), isTrue,
          reason: 'sin escaneo previo no se sabe el total: '
              'el LRU debe correr y fijarlo');
    });

    test('bajo el umbral, las descargas suman sin pedir escaneo', () {
      final c = ContadorBytesCacheFotos()..fijarTotal(100 * 1024 * 1024);
      expect(c.registrarDescarga(50 * 1024 * 1024, max), isFalse);
      expect(c.total, 150 * 1024 * 1024);
      expect(c.registrarDescarga(49 * 1024 * 1024, max), isFalse);
      expect(c.total, 199 * 1024 * 1024);
    });

    test('al cruzar el umbral, la descarga pide LRU', () {
      final c = ContadorBytesCacheFotos()..fijarTotal(max - 10);
      expect(c.registrarDescarga(11, max), isTrue);
      expect(c.total, max + 1);
    });

    test('tras el escaneo/expulsión, fijarTotal manda', () {
      final c = ContadorBytesCacheFotos()..fijarTotal(max + 5);
      expect(c.registrarDescarga(1, max), isTrue);
      c.fijarTotal(max - 100); // el LRU expulsó hasta bajar
      expect(c.registrarDescarga(50, max), isFalse);
      expect(c.total, max - 50);
    });

    test('desconocer (invalidación) fuerza re-escaneo y vaciar '
        'deja el total en 0', () {
      final c = ContadorBytesCacheFotos()..fijarTotal(1234);
      c.desconocer();
      expect(c.total, isNull);
      expect(c.registrarDescarga(1, max), isTrue);
      c.vaciar();
      expect(c.total, 0);
      expect(c.registrarDescarga(1024, max), isFalse,
          reason: 'con la caché vacía y conocida, una descarga '
              'pequeña no paga ningún escaneo');
    });
  });

  group('A3c-01 · contrato de fuente en FotoCache', () {
    final src = File('lib/fotos.dart').readAsStringSync();

    test('_descargarRed ya no llama a _aplicarLRU sin condición', () {
      expect(src.contains('await _aplicarLRU();\n      return f;'),
          isFalse,
          reason: 'la llamada incondicional tras cada descarga '
              'es el defecto de la pieza');
      expect(
          src.contains('_contadorCache.registrarDescarga('), isTrue);
    });

    test('_aplicarLRU refija el contador con el escaneo', () {
      expect(src.contains('_contadorCache.fijarTotal(totalBytes)'),
          isTrue);
    });
  });
}
