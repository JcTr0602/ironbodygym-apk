// Gestión 1.45 · Hoja «Acciones rápidas» variante A
// (elección de Jc 2026-12-04): grupos en tarjetas con la
// explicación a la vista, Cobrar de héroe y la fila
// NUEVA «Ver ficha y plan». El contrato de retorno de
// la hoja (las claves de acción) no cambia.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  final fuente = File('lib/ui/buscar.dart').readAsStringSync();
  // La región del menú rápido: desde _menuRapido hasta
  // el final de su switch.
  final menu = fuente.substring(
      fuente.indexOf('Future<void> _menuRapido'),
      fuente.indexOf('/// Cadena de avisos a los seleccionados'));

  test('el héroe es Cobrar y los grupos de la variante A '
      'están con su explicación', () {
    expect(menu, contains('COBRAR MES'));
    expect(menu, contains("grupo('DINERO'"));
    expect(menu, contains("grupo('COMUNICACIÓN'"));
    expect(menu, contains("grupo('SU CUENTA Y SU PLAN'"));
    expect(menu, contains('Cobro del día, sin nombre'));
    expect(menu, contains('Venta a nombre de'));
    expect(menu, contains('lleva el aviso de vencimiento'));
  });

  test('la fila nueva «Ver ficha y plan» existe, va '
      'marcada NUEVA y su acción abre la ficha SIN '
      'modo edición', () {
    expect(menu, contains('Ver ficha y plan'));
    expect(menu, contains('Su ficha completa, plan y progreso'));
    expect(menu, contains('NUEVA'));
    expect(menu, contains("case 'ficha':"));
    // La ficha de 'ficha' no lleva editarAlAbrir (eso
    // es de 'editar', que va por _ejecutarSwipe).
    final casoFicha = menu.substring(menu.indexOf("case 'ficha':"));
    expect(casoFicha.substring(0, 400),
        isNot(contains('editarAlAbrir')));
  });

  test('la hoja plana vieja ya no está: fuera la '
      'etiqueta suelta «Acciones rápidas» del cuerpo '
      '(queda solo el tooltip de la fila)', () {
    expect("'Acciones rápidas'".allMatches(fuente).length, 1,
        reason: 'solo el tooltip de la fila conserva '
            'el nombre; el cuerpo ya se organiza por '
            'grupos con el estado del cliente arriba');
    expect(menu, isNot(contains("Text('Cobrar mes')")),
        reason: 'Cobrar ya no es una fila más: es el '
            'héroe de la hoja');
  });

  test('el importe NO se pinta en el héroe (la hoja no '
      'tiene el motor de tarifas)', () {
    final heroe = menu.substring(
        menu.indexOf('COBRAR MES') - 200,
        menu.indexOf('COBRAR MES') + 900);
    expect(heroe, isNot(contains('CUP')),
        reason: 'un importe posiblemente falso en el '
            'botón de cobrar es peor que ninguno; el '
            'flujo de cobro lo calcula al abrir');
  });
}
