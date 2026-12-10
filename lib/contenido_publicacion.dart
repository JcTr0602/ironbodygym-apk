/// P-GES-69 (Gestión 1.48, F-CON): reglas puras de publicación
/// de contenido (GymPedia/Guía) sobre instantánea.
///
/// - La publicación/retirada trabaja sobre una instantánea
///   inmutable con `opUuid` ESTABLE: un reintento de la misma
///   intención reusa el mismo uuid (no duplica la op).
/// - Los textos honestos dicen «Encolada para…» mientras la op
///   espera sincronizar; «Publicado» solo lo dice el servidor
///   al confirmar, nunca la pantalla al encolar.
/// - La imagen vieja solo se borra cuando el borrador que
///   apunta a la nueva ya persistió (transaccional).
library;

import 'dart:convert';

/// Texto al encolar una publicación (nunca «Publicado»).
const String kTextoEncoladaPublicar =
    'Encolada para publicar. Se enviará al servidor al sincronizar.';

/// Texto al encolar una retirada (nunca «Retirado» a secas).
const String kTextoEncoladaRetirar =
    'Encolada para retirar. Se aplicará al sincronizar.';

/// ¿Puede borrarse el archivo de imagen anterior? Solo tras
/// persistir el borrador/artículo que ya apunta a la nueva:
/// borrar antes dejaría el contenido apuntando a un hueco.
bool puedeBorrarImagenAnterior({
  required bool nuevoPersistido,
  required bool persistidoApuntaNueva,
}) =>
    nuevoPersistido && persistidoApuntaNueva;

/// Instantánea inmutable de un artículo en el momento de
/// publicar/retirar. El mapa queda congelado (copia profunda
/// vía JSON) y el [opUuid] se fija al crearla: las fases
/// reanudables reusan ESTA instantánea, no releen el editor.
class InstantaneaPublicacion {
  final Map<String, dynamic> articulo;
  final String opUuid;
  final String slug;

  InstantaneaPublicacion._(this.articulo, this.opUuid, this.slug);

  factory InstantaneaPublicacion.crear(
      Map<String, dynamic> articulo, String opUuid) {
    final copia = Map<String, dynamic>.unmodifiable(
        jsonDecode(jsonEncode(articulo)) as Map<String, dynamic>);
    return InstantaneaPublicacion._(copia, opUuid, '${copia['id'] ?? ''}');
  }

  /// Payload de la op: la instantánea + la revisión base (CAS).
  Map<String, dynamic> payload({int? baseRevision, String? solicitudId}) {
    final p = Map<String, dynamic>.from(articulo);
    if (baseRevision != null) p['base_revision'] = baseRevision;
    if (solicitudId != null && solicitudId.isNotEmpty) {
      p['solicitud_id'] = solicitudId;
    }
    return p;
  }
}

/// Migración de clave de borrador al renombrar el slug en
/// borrador: devuelve la clave vieja a eliminar tras guardar
/// la nueva, o null si no hay migración (mismo slug, slug
/// nuevo vacío o el artículo ya está publicado — publicado
/// no se renombra).
String? claveBorradorAMigrar({
  required String slugAnteriorPersistido,
  required String slugNuevo,
  required bool hayPublicado,
}) {
  if (hayPublicado) return null;
  final viejo = slugAnteriorPersistido.trim();
  final nuevo = slugNuevo.trim();
  if (viejo.isEmpty || nuevo.isEmpty || viejo == nuevo) return null;
  return viejo;
}
