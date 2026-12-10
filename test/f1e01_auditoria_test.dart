import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/auditoria_persona.dart';
import 'package:ironbody_gym/entrenador_identidad.dart';

void main() {
  const persona = PersonaApk(id: 'uuid-1', telegramId: 111, nombre: 'Gabriel');

  DineroAuditado dinero(List<Map<String, dynamic>> pagos,
          {bool esDueno = false}) =>
      auditarDineroPersona(
        persona: persona,
        desdeIso: '2026-12-01',
        hastaIso: '2026-12-31',
        pagos: pagos,
        pagosDiarios: const [],
        ventasSuplementos: const [],
        ventasServicios: const [],
        cierres: const [],
        esDueno: esDueno,
      );

  group('F1E-01', () {
    test('filaEsDePersona acepta registrado_por como nombre', () {
      expect(
        filaEsDePersona({'registrado_por': 'Gabriel'}, persona),
        isTrue,
      );
      expect(
        filaEsDePersona({'registrado_por': 'Otro'}, persona),
        isFalse,
      );
    });

    test('pago con anulado como texto 1 no suma', () {
      final d = dinero([
        {
          'fecha': '2026-12-05',
          'monto': 4000,
          'metodo': 'efectivo',
          'telegram_id': 111,
          'anulado': '1',
        },
        {
          'fecha': '2026-12-05',
          'monto': 4000,
          'metodo': 'efectivo',
          'telegram_id': 111,
        },
      ]);
      expect(d.pagosMes, 1);
      expect(d.mensualEfectivo, 4000);
    });

    test('CAMPO-15: el dueño no genera pendiente propio', () {
      final pago = {
        'fecha': '2026-12-05',
        'monto': 4000,
        'metodo': 'efectivo',
        'telegram_id': 111,
      };
      expect(dinero([pago]).pendienteGenerado, 4000);
      expect(dinero([pago], esDueno: true).pendienteGenerado, 0);
      expect(dinero([pago], esDueno: true).mensualEfectivo, 4000);
    });

    test('homónimo sin tid en el mapa cae a clave nom:', () {
      // tidPorNombreEntrenador ya no incluye nombres ambiguos:
      // la fila vieja sin telegram_user_id no se atribuye a
      // ningún tid.
      final clave = claveIdentidadEntrenador(
        {'registrado_por_nombre': 'Gabriel'},
        tidPorNombre: const {},
      );
      expect(clave, 'nom:gabriel');
    });
  });
}
