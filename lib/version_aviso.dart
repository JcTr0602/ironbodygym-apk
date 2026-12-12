/// VER-5 (aviso de versión de Gestión): el veredicto suave
/// del staff, calculado EN LOCAL tras el pull con los
/// umbrales que el puente publica en los ajustes
/// (`gestion_version_*`, VER-1) y la versión instalada.
///
/// La decisión de Jc (2026-11-26) manda sobre el diseño
/// original: el mecanismo SOLO notifica, NUNCA bloquea —
/// ni siquiera bajo la mínima se pausa la sync ni se
/// levanta capa alguna; la «mínima» solo endurece el
/// texto del aviso.
///
/// Funciones puras, sin Flutter ni red: la pantalla pasa
/// los ajustes locales, la versión instalada y los relojes
/// (el de La Habana para la gracia por fecha; el instante
/// real para la gracia por instante ISO).
library;

/// El veredicto de versión de Gestión: 'ok',
/// 'recomendada' (hay una más nueva) o 'minima' (bajo la
/// mínima con la gracia vencida). [instalada] va sin el
/// +build; [ultima]/[minima]/[nota] son null si el dueño
/// no los fijó.
class VeredictoVersionGestion {
  final String estado;
  final String instalada;
  final String? ultima;
  final String? minima;
  final String? nota;

  const VeredictoVersionGestion({
    required this.estado,
    required this.instalada,
    this.ultima,
    this.minima,
    this.nota,
  });

  bool get requiereAviso => estado == 'recomendada' || estado == 'minima';
  bool get esMinima => estado == 'minima';

  /// La versión a la que el aviso empuja (la última si
  /// está fijada; si no, la mínima): es la identidad de
  /// «esta» ventana — una vez por objetivo.
  String? get versionObjetivo => ultima ?? minima;
}

/// Comparación ESTRICTA de versiones: numérica por
/// partes, ignora el +build, las partes ausentes valen 0.
/// Devuelve -1/0/1, o null si alguna parte no es un
/// número limpio (versión ilegible: no se juzga).
/// (esVersionMayor de negocio.dart no sirve aquí: trata
/// lo ilegible como 0 y juzgaría a ciegas.)
/// A4A-06 (1.49): el RegExp de «solo dígitos» se
/// compila una vez, no por componente y llamada.
final RegExp _reSoloDigitos = RegExp(r'^\d+$');

int? compararVersionesEstricto(String a, String b) {
  List<int>? partes(String v) {
    final nucleo = v.trim().split('+').first.trim();
    if (nucleo.isEmpty) return null;
    final out = <int>[];
    for (final p in nucleo.split('.')) {
      // Solo dígitos (la misma regla del servidor: un
      // umbral o una instalada con letras no se juzga).
      if (!_reSoloDigitos.hasMatch(p.trim())) return null;
      out.add(int.parse(p.trim()));
    }
    return out;
  }

  final pa = partes(a);
  final pb = partes(b);
  if (pa == null || pb == null) return null;
  final n = pa.length > pb.length ? pa.length : pb.length;
  for (var i = 0; i < n; i++) {
    final x = i < pa.length ? pa[i] : 0;
    final y = i < pb.length ? pb[i] : 0;
    if (x != y) return x < y ? -1 : 1;
  }
  return 0;
}

/// ¿[v] es una versión juzgable (la misma regla que el
/// servidor aplica a los umbrales y a la instalada)?
bool esVersionJuzgable(String? v) {
  if (v == null) return false;
  final s = v.trim().split('+').first.trim();
  if (s.isEmpty) return false;
  return compararVersionesEstricto(s, s) != null;
}

String? _ajusteTexto(Map<String, dynamic> ajustes, String clave) {
  final v = ajustes[clave];
  if (v == null) return null;
  final s = '$v'.trim();
  return s.isEmpty ? null : s;
}

/// El veredicto de Gestión desde los ajustes locales.
/// Null si no hay veredicto posible: instalada ilegible
/// o ningún umbral válido publicado (mecanismo desarmado
/// = comportamiento idéntico a hoy). La gracia replica
/// la del servidor: `minima_desde` como fecha AAAA-MM-DD
/// rige desde ese día habanero; como instante ISO, desde
/// ese instante.
VeredictoVersionGestion? veredictoVersionGestion({
  required String? instaladaCruda,
  required Map<String, dynamic> ajustes,
  required DateTime hoyHabana,
  required DateTime ahoraReal,
}) {
  final instalada = (instaladaCruda ?? '').trim().split('+').first.trim();
  if (!esVersionJuzgable(instalada)) return null;
  var ultima = _ajusteTexto(ajustes, 'gestion_version_ultima');
  var minima = _ajusteTexto(ajustes, 'gestion_version_minima');
  if (!esVersionJuzgable(ultima)) ultima = null;
  if (!esVersionJuzgable(minima)) minima = null;
  if (ultima == null && minima == null) return null;
  final nota = _ajusteTexto(ajustes, 'gestion_version_nota');

  String estado;
  if (minima != null && compararVersionesEstricto(instalada, minima)! < 0) {
    var enGracia = false;
    final desde = _ajusteTexto(ajustes, 'gestion_version_minima_desde');
    if (desde != null) {
      if (RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(desde)) {
        final f = DateTime.tryParse(desde);
        if (f != null) {
          final hoy = DateTime(hoyHabana.year, hoyHabana.month, hoyHabana.day);
          enGracia = hoy.isBefore(f);
        }
      } else {
        final instante = DateTime.tryParse(desde);
        if (instante != null) {
          enGracia = ahoraReal.isBefore(instante);
        }
      }
    }
    estado = enGracia ? 'recomendada' : 'minima';
  } else if (ultima != null &&
      compararVersionesEstricto(instalada, ultima)! < 0) {
    estado = 'recomendada';
  } else {
    estado = 'ok';
  }
  return VeredictoVersionGestion(
    estado: estado,
    instalada: instalada,
    ultima: ultima,
    minima: minima,
    nota: nota,
  );
}

/// El texto de la banda de la principal (una línea).
String textoBandaVersionGestion(VeredictoVersionGestion v) {
  if (v.esMinima) {
    return 'Tu Gestión (${v.instalada}) quedó por debajo de la '
        'versión mínima (${v.minima}). Pide el ZIP nuevo cuanto '
        'antes; mientras tanto puedes seguir trabajando.';
  }
  return 'Hay una versión nueva de Gestión: la ${v.versionObjetivo}. '
      'Pide el ZIP nuevo.';
}

/// Título de la ventana del aviso (una vez por objetivo).
String tituloVentanaVersionGestion(VeredictoVersionGestion v) =>
    v.esMinima ? 'Actualiza Gestión cuanto antes' : 'Nueva versión de Gestión';

/// Cuerpo de la ventana del aviso. Sin lenguaje de
/// bloqueo: la decisión de Jc es que ni bajo la mínima
/// se pausa nada — el aviso pide, no impide.
String cuerpoVentanaVersionGestion(VeredictoVersionGestion v) {
  final buffer = StringBuffer();
  if (v.esMinima) {
    buffer.write('Esta Gestión (${v.instalada}) quedó por debajo '
        'de la versión mínima (${v.minima}). Pídele a Jc el ZIP '
        'nuevo cuanto antes e instálalo encima: no pierdes '
        'ningún dato. Mientras tanto puedes seguir trabajando '
        'y sincronizando como siempre.');
  } else {
    buffer.write('Ya está la versión ${v.versionObjetivo} de '
        'Gestión y este teléfono sigue en la ${v.instalada}. '
        'Pídele a Jc el ZIP nuevo e instálalo encima cuando '
        'puedas: no pierdes ningún dato.');
  }
  final nota = v.nota;
  if (nota != null && nota.isNotEmpty) {
    buffer.write('\n\n$nota');
  }
  return buffer.toString();
}

/// El texto pre-relleno de WhatsApp para pedir el ZIP
/// (al número del dueño, el mismo de Clientes con el
/// prefijo de Cuba: 53 + 58191577).
String textoWhatsAppVersionGestion(VeredictoVersionGestion v) =>
    'Hola, necesito actualizar la app de Gestión de Iron Body Gym. '
    'Tengo la versión ${v.instalada} y me pide la '
    '${v.versionObjetivo}. ¿Me pasas el ZIP?';

Uri uriWhatsAppVersionGestion(VeredictoVersionGestion v) => Uri.parse(
    'https://wa.me/5358191577?text='
    '${Uri.encodeComponent(textoWhatsAppVersionGestion(v))}');
