// Ajustes de los veredictos de Argón 1.25 y 1.26:
// puras tocadas (buscador del Panel). El grupo de
// seleccionRepetirCobro se retiró en la 1.37 (137-25)
// con la función: la rama «repetir» era código muerto.
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/panel_buscador.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

void main() {
  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await Supabase.initialize(url: 'http://127.0.0.1:9', anonKey: 'dummy');
  });

  group('buscarClientesPanel (Argón 1.25 ALTA)', () {
    final clientes = [
      {'id': 1, 'nombre': 'Ana Normal', 'telefono': '58111111'},
      {
        'id': 2,
        'nombre': 'Beto Protegido',
        'telefono': '58222222',
        'protegido': 1,
      },
      {
        'id': 3,
        'nombre': 'Cora Protegida',
        'telefono': '58333333',
        'protegido': '1',
      },
    ];

    test('sin sesión de dueño, los protegidos no salen', () {
      // La sesión dummy no es de dueño: la vista protegida
      // falla cerrada y el filtro los excluye.
      expect(buscarClientesPanel('Ana', clientes)
          .map((c) => c['id']), [1]);
      expect(buscarClientesPanel('Beto', clientes), isEmpty);
      expect(buscarClientesPanel('Cora', clientes), isEmpty);
    });

    test('el teléfono de un protegido tampoco lo delata', () {
      final r = buscarClientesPanel('58222222', clientes);
      expect(r, isEmpty);
    });
  });
}
