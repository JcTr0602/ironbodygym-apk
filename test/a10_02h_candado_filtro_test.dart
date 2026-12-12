/// 1.49 (A10-02·h) — personasCandadoFiltradas con la
/// normalización de una pasada + memo: los resultados del
/// filtro del buscador del candado son los de siempre
/// (nombre sin tildes, teléfono/id por dígitos en las dos
/// direcciones, invitado convertido fuera).
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/invitados.dart';
import 'package:ironbody_gym/ui/panel_candado.dart';

void main() {
  final clientes = <Map<String, dynamic>>[
    {'id': 1, 'nombre': 'José Pérez', 'telefono': '58191234'},
    {'id': 2, 'nombre': 'Ana Núñez', 'movil': '51112233'},
    {'id': 3, 'nombre': 'Luis', 'telefono': '5354443333'},
    {'id': 777, 'nombre': 'Otro', 'telefono': '50001111'},
  ];
  final invitados = <InvitadoResumen>[
    const InvitadoResumen(
        id: 'inv-1', nombre: 'María', telefono: '59998877', estado: 'activo'),
    const InvitadoResumen(
        id: 'inv-2',
        nombre: 'Pedro',
        telefono: '52221100',
        estado: 'convertido'),
  ];

  List<String> ids(String q) => personasCandadoFiltradas(
        clientes: clientes,
        invitados: invitados,
        consulta: q,
      ).map((p) => p.id).toList();

  test('sin consulta: todos menos el invitado convertido', () {
    expect(ids(''), ['1', '2', '3', '777', 'inv-1']);
  });

  test('nombre sin tildes ni ñ, en minúsculas', () {
    expect(ids('jose'), ['1']);
    expect(ids('NUNEZ'), ['2']);
    expect(ids('maria'), ['inv-1']);
  });

  test('teléfono por dígitos, con y sin prefijo 53', () {
    expect(ids('5819'), ['1']);
    expect(ids('53 5819 1234'), ['1']);
    // La fila trae el 53 y la consulta no: también casa.
    expect(ids('54443333'), ['3']);
  });

  test('id exacto por dígitos (rama de id, ≥3 dígitos)', () {
    expect(ids('777'), ['777']);
  });

  test('repetir la consulta da el mismo resultado (memo)', () {
    expect(ids('jose'), ids('jose'));
    expect(ids('5819'), ids('5819'));
  });
}
