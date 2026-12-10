import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/contenido_publicacion.dart';

void main() {
  group('P-GES-69 · publicación sobre instantánea', () {
    test('textos honestos: encolada, nunca publicado', () {
      expect(kTextoEncoladaPublicar, contains('Encolada para publicar'));
      expect(kTextoEncoladaPublicar, isNot(startsWith('Publicado')));
      expect(kTextoEncoladaRetirar, contains('Encolada para retirar'));
    });

    test('instantánea inmutable y opUuid estable', () {
      final a = {'id': 'tecnica-x', 'titulo': 'X', 'pasos': ['a']};
      final s = InstantaneaPublicacion.crear(a, 'uuid-1');
      a['titulo'] = 'CAMBIADO';
      (a['pasos'] as List).add('b');
      expect(s.articulo['titulo'], 'X');
      expect((s.articulo['pasos'] as List).length, 1);
      expect(s.opUuid, 'uuid-1');
      expect(s.slug, 'tecnica-x');
      expect(() => s.articulo['titulo'] = 'y', throwsUnsupportedError);
      final p = s.payload(baseRevision: 3, solicitudId: 's1');
      expect(p['base_revision'], 3);
      expect(p['solicitud_id'], 's1');
    });

    test('imagen vieja solo se borra tras persistir la nueva', () {
      expect(
          puedeBorrarImagenAnterior(
              nuevoPersistido: true, persistidoApuntaNueva: true),
          isTrue);
      expect(
          puedeBorrarImagenAnterior(
              nuevoPersistido: false, persistidoApuntaNueva: true),
          isFalse);
      expect(
          puedeBorrarImagenAnterior(
              nuevoPersistido: true, persistidoApuntaNueva: false),
          isFalse);
    });

    test('migración de clave de borrador al renombrar slug', () {
      expect(
          claveBorradorAMigrar(
              slugAnteriorPersistido: 'viejo',
              slugNuevo: 'nuevo',
              hayPublicado: false),
          'viejo');
      expect(
          claveBorradorAMigrar(
              slugAnteriorPersistido: 'viejo',
              slugNuevo: 'nuevo',
              hayPublicado: true),
          isNull);
      expect(
          claveBorradorAMigrar(
              slugAnteriorPersistido: 'mismo',
              slugNuevo: 'mismo',
              hayPublicado: false),
          isNull);
      expect(
          claveBorradorAMigrar(
              slugAnteriorPersistido: '',
              slugNuevo: 'nuevo',
              hayPublicado: false),
          isNull);
    });
  });
}
