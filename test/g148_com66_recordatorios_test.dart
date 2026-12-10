/// P-GES-66 (1.48, F-COM): recordatorios — permiso como
/// enum cerrado y hora de avisos en HH:MM.
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/notificaciones_recordatorios.dart';

void main() {
  group('permisoNotifDesdeTexto: enum cerrado fail-closed', () {
    test('los tres estados conocidos', () {
      expect(permisoNotifDesdeTexto('concedido'),
          PermisoNotif.concedido);
      expect(permisoNotifDesdeTexto('denegado'), PermisoNotif.denegado);
      expect(permisoNotifDesdeTexto('desconocido'),
          PermisoNotif.desconocido);
    });

    test('un texto nuevo o vacío NO se pinta como concedido', () {
      expect(permisoNotifDesdeTexto('otro_estado'),
          PermisoNotif.desconocido);
      expect(permisoNotifDesdeTexto(''), PermisoNotif.desconocido);
    });
  });

  group('formatoHoraAvisos: HH:MM', () {
    test('con ceros a la izquierda', () {
      expect(formatoHoraAvisos(8), '08:00');
      expect(formatoHoraAvisos(7, 5), '07:05');
      expect(formatoHoraAvisos(21, 30), '21:30');
      expect(formatoHoraAvisos(0), '00:00');
    });
  });
}
