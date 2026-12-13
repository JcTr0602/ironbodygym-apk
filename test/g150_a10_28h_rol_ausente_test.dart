/// A10-28·h (Gestión 1.50) — la etiqueta de rol de la
/// pantalla de accesos: un rol ausente o desconocido se
/// presenta «Sin clasificar» (etiquetaRolUsuario /
/// etiquetaRolCrudo), nunca disfrazado de «Entrenador».
/// La fila de Usuarios ya no sustituye el rol ausente por
/// 'entrenador' antes de etiquetar.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/usuarios.dart';

void main() {
  test('A10-28·h · rol ausente = Sin clasificar, no Entrenador', () {
    expect(etiquetaRolUsuario(''), 'Sin clasificar');
    expect(etiquetaRolUsuario('cualquiera'), 'Sin clasificar');
  });

  test('A10-28·h · roles reales conservan su etiqueta', () {
    expect(etiquetaRolUsuario('entrenador'), 'Entrenador');
    expect(etiquetaRolUsuario('admin'), 'Administrador');
    expect(etiquetaRolUsuario('dueno'), 'Dueño');
    expect(etiquetaRolUsuario('solo_lectura'), 'Solo lectura');
  });
}
