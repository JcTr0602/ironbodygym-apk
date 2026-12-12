// 1.50 · A6b-30 — el borrado local de una foto moderada usa
// el cliente capturado a la salida (el de la foto), no el
// widget.clienteId vivo tras la RPC, y corre aunque la
// sección se haya desmontado.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  final src = File('lib/ui/fotos_progreso_nube_ficha.dart').readAsStringSync();

  test('la moderación captura el cliente a la salida y lo pasa al borrado',
      () {
    final ini = src.indexOf('Future<bool> _eliminarFotoModeracion');
    final f = src.substring(ini, src.indexOf('_eliminarSeleccion', ini));
    expect(f, contains('final clienteSalida = widget.clienteId;'));
    expect(f, contains('_borrarFotoLocal(fotoId, clienteId: clienteSalida);'));
  });

  test('_borrarFotoLocal usa el cliente dado y no exige mounted para el disco',
      () {
    final ini = src.indexOf('void _borrarFotoLocal');
    final f = src.substring(ini, ini + 800);
    expect(f, contains('borrarFoto(clienteId ?? widget.clienteId, fotoId)'));
    final iDisco = f.indexOf('borrarFoto(');
    final iMounted = f.indexOf('if (!mounted) return;');
    expect(iMounted, greaterThan(iDisco));
  });
}
