import 'dart:convert';

/// v1.4.4 (v33): validación local de artículos GymPedia, espejo de
/// `_validar_articulo_gympedia` del servidor (los mismos topes, en
/// BYTES UTF-8, no en caracteres). El servidor sigue siendo la
/// autoridad: esto solo evita encolar una op condenada al rechazo.
class GympediaValidacion {
  static const List<String> categorias = [
    'empieza-aqui',
    'entrenamiento',
    'nutricion',
    'suplementos',
    'descanso',
    'mitos',
    'tecnica',
  ];

  static const List<String> sellos = ['verde', 'amarillo', 'gris'];

  static const Map<String, String> nombreCategoria = {
    'empieza-aqui': 'Empieza aquí',
    'entrenamiento': 'Entrenamiento',
    'nutricion': 'Nutrición',
    'suplementos': 'Suplementos',
    'descanso': 'Descanso y recuperación',
    'mitos': 'Mitos',
    'tecnica': 'Técnica de ejercicios',
  };

  static final RegExp _reSlug = RegExp(r'^[a-z0-9]+(-[a-z0-9]+)*$');

  static int bytes(String s) => utf8.encode(s).length;

  /// Buscador de GymPedia (20/25, PURO): coincide por título,
  /// slug o nombre de categoría, sin mayúsculas.
  /// 1.36 H-C2 (136-956, pura): minúsculas y sin
  /// acentos (mapeo 1:1, el mismo criterio que el
  /// sinTildes de Actividad) para comparar la búsqueda.
  static String _normalizarBusqueda(String s) {
    const con = 'áéíóúüñÁÉÍÓÚÜÑ';
    const sin = 'aeiouunAEIOUUN';
    final lower = s.toLowerCase();
    final buf = StringBuffer();
    for (var i = 0; i < lower.length; i++) {
      final c = lower[i];
      final idx = con.indexOf(c);
      buf.write(idx >= 0 ? sin[idx] : c);
    }
    return buf.toString();
  }

  static bool coincideBusqueda(
      Map<String, dynamic> articulo, String texto) {
    // 136-956: la coincidencia ignora acentos además de
    // mayúsculas: «nutricion» encuentra «Nutrición».
    final q = _normalizarBusqueda(texto.trim());
    if (q.isEmpty) return true;
    final cat = '${articulo['categoria'] ?? ''}';
    final nombreCat =
        _normalizarBusqueda(nombreCategoria[cat] ?? '');
    return _normalizarBusqueda('${articulo['titulo'] ?? ''}')
            .contains(q) ||
        _normalizarBusqueda(
                '${articulo['slug'] ?? articulo['id'] ?? ''}')
            .contains(q) ||
        nombreCat.contains(q);
  }

  static bool slugValido(String slug) =>
      slug.isNotEmpty && slug.length <= 80 && _reSlug.hasMatch(slug);

  /// Valida un artículo con la forma del payload de publicación.
  /// [slugsPublicados] = ids presentes en el espejo (para related_ids,
  /// igual que el servidor valida contra los publicados en gym.db).
  /// Devuelve errores legibles; lista vacía = válido.
  static List<String> validar(Map<String, dynamic> a,
      {required Set<String> slugsPublicados}) {
    final errores = <String>[];
    final slug = '${a['id'] ?? ''}';
    if (!slugValido(slug)) {
      errores.add(
          'El identificador (slug) debe ser minúsculas, números y guiones, sin espacios ni tildes (máx. 80).');
    }
    final titulo = '${a['titulo'] ?? ''}';
    if (titulo.trim().isEmpty) errores.add('Falta el título.');
    if (bytes(titulo) > 300) errores.add('El título supera los 300 bytes.');
    if (!categorias.contains('${a['categoria'] ?? ''}')) {
      errores.add('Categoría no válida.');
    }
    // Ronda 17 M3-H2: el nivel solo admite 'esencial' o 'plus'.
    if (!const ['esencial', 'plus'].contains('${a['nivel'] ?? ''}')) {
      errores.add('Nivel de acceso no válido.');
    }
    final esencial = '${a['lo_esencial'] ?? ''}';
    if (esencial.trim().isEmpty) errores.add('Falta «Lo esencial».');
    if (bytes(esencial) > 500) {
      errores.add('«Lo esencial» supera los 500 bytes.');
    }
    final explicacion = '${a['explicacion_md'] ?? ''}';
    if (explicacion.trim().isEmpty) errores.add('Falta la explicación.');
    if (bytes(explicacion) > 8192) {
      errores.add('La explicación supera los 8192 bytes.');
    }
    for (final campo in ['pasos', 'errores']) {
      final lista = a[campo];
      // Tipos estrictos (panel 2026-10-21), espejo del servidor:
      // ausente = lista vacía (válido); presente con un tipo raro
      // es un error explícito, no un pase en silencio.
      if (lista == null) continue;
      if (lista is! List) {
        errores.add('«$campo» debe ser una lista.');
        continue;
      }
      if (lista.length > 10) {
        errores.add('«$campo» admite como máximo 10 elementos.');
      }
      for (final item in lista) {
        if (item is! String) {
          errores.add('Cada elemento de «$campo» debe ser texto.');
          break;
        }
        // F1E-12: un elemento vacío o de solo espacios es
        // una viñeta vacía publicable — se rechaza como en
        // el resto del archivo y en GuiaValidacion.
        if (item.trim().isEmpty) {
          errores.add('Un elemento de «$campo» está vacío.');
          break;
        }
        if (bytes(item) > 300) {
          errores.add('Un elemento de «$campo» supera los 300 bytes.');
          break;
        }
      }
    }
    final refs = a['referencias'];
    if (refs is! List || refs.length < 2 || refs.length > 6) {
      errores.add('Las referencias deben ser entre 2 y 6.');
    } else {
      for (final r in refs) {
        if (r is! Map ||
            '${r['titulo'] ?? ''}'.trim().isEmpty ||
            '${r['fuente'] ?? ''}'.trim().isEmpty ||
            '${r['url'] ?? ''}'.trim().isEmpty) {
          errores.add('Cada referencia necesita título, fuente y enlace.');
          break;
        }
        final url = '${r['url']}';
        // F1E-12: no basta el prefijo — 'https://' desnudo
        // o con espacios pasaba y se publicaba un enlace
        // roto. La URL debe parsear y tener host.
        final uri = Uri.tryParse(url.trim());
        if (uri == null ||
            !(uri.scheme == 'http' || uri.scheme == 'https') ||
            uri.host.isEmpty) {
          errores.add('Los enlaces de referencias deben ser '
              'URL completas (http/https con dominio).');
          break;
        }
      }
    }
    if (!sellos.contains('${a['sello'] ?? ''}')) {
      errores.add('Sello no válido.');
    }
    final rel = a['related_ids'];
    if (rel != null && rel is! List) {
      errores.add('Los artículos relacionados deben ser una lista.');
    } else if (rel is List) {
      if (rel.length > 6) {
        errores.add('Como máximo 6 artículos relacionados.');
      }
      final vistos = <String>{};
      for (final r in rel) {
        final s = '$r';
        if (!slugValido(s)) {
          errores.add('Relacionado con formato no válido: $s');
        } else if (s == slug) {
          errores.add('Un artículo no puede relacionarse consigo mismo.');
        } else if (!vistos.add(s)) {
          errores.add('Relacionado repetido: $s');
        } else if (!slugsPublicados.contains(s)) {
          errores.add('El relacionado «$s» no está publicado.');
        }
      }
    }
    try {
      if (bytes(jsonEncode(a)) > 12288) {
        errores.add('El artículo completo supera los 12288 bytes.');
      }
    } catch (_) {
      // Serializar es parte de validar (panel): si no se puede
      // codificar, el artículo no es publicable.
      errores.add('El artículo no se pudo serializar.');
    }
    return errores;
  }
}
