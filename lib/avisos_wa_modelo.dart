/// P-GES-62 (1.48, F-COM): modelo ÚNICO del aviso de la
/// bandeja WhatsApp (variante B).
///
/// Antes cada superficie derivaba el estado del aviso por
/// su cuenta (la franja contaba una cosa, la tarjeta otra y
/// el lote otra): un mismo aviso podía salir «hecho» en el
/// progreso y «pendiente» en su tarjeta. Aquí vive la
/// clasificación: UN [AvisoClasificado] por aviso, con
/// estados EXCLUYENTES y precedencia cerrada, del que
/// derivan franja, secciones, progreso y resumen de lote.
///
/// Precedencia (la primera que aplica manda):
/// 1. atendido — el dueño lo marcó hoy (SQLite).
/// 2. enviadoSistema — el sistema ya lo envió solo hoy.
/// 3. falloActivo — el envío automático de ESE cliente y
///    ESE tipo falló hoy (clave tipo+cliente).
/// 4. sinTelefono — no hay número al que escribir.
/// 5. pendiente — todo lo demás.
///
/// Titular de decisión nº 14 (check «Atendido»
/// instantáneo): SIN DECIDIR — esta pieza no toca el gesto
/// del check; la clasificación solo LEE la marca.
library;

/// Tipos que la bandeja sabe seccionar. Todo tipo fuera de
/// este conjunto cae en la sección «Otros avisos»: nada
/// contado en la franja puede quedar sin tarjeta.
const tiposSeccionBandejaWa = {
  'vencido',
  'vence_hoy',
  'por_vencer',
  'recibo',
  'cumple',
};

/// El tipo del aviso en el vocabulario del REGISTRO de
/// envíos automáticos (vencimiento/recibo/cumple), o null
/// si no tiene espejo allí.
String? tipoRegistroDeAvisoWa(String tipo) => switch (tipo) {
      'vencido' || 'vence_hoy' || 'por_vencer' => 'vencimiento',
      'recibo' => 'recibo',
      'cumple' => 'cumple',
      _ => null,
    };

/// Clave tipo+cliente para cruzar un aviso con el registro
/// de envíos/fallos del sistema ('vencimiento:123').
/// Null si el aviso no tiene espejo en el registro o no
/// trae cliente válido.
String? claveRegistroAvisoWa(Map<String, dynamic> aviso) {
  final t = tipoRegistroDeAvisoWa('${aviso['tipo'] ?? ''}');
  if (t == null) return null;
  final cid = (aviso['cliente_id'] as num?)?.toInt() ?? 0;
  if (cid <= 0) return null;
  return '$t:$cid';
}

enum EstadoAvisoWa {
  atendido,
  enviadoSistema,
  falloActivo,
  sinTelefono,
  pendiente,
}

/// Un aviso con su estado único ya derivado.
class AvisoClasificado {
  final Map<String, dynamic> aviso;
  final EstadoAvisoWa estado;

  /// Clave de la marca de atendido (tipo+cliente_id).
  final String clave;

  const AvisoClasificado({
    required this.aviso,
    required this.estado,
    required this.clave,
  });

  /// «Hecho» para el progreso y la franja: lo marcó el
  /// dueño o ya lo envió el sistema.
  bool get hecho =>
      estado == EstadoAvisoWa.atendido ||
      estado == EstadoAvisoWa.enviadoSistema;
}

/// Clasifica TODOS los avisos con la precedencia cerrada.
/// [tocados]: claves tipo+cliente_id marcadas hoy.
/// [enviadosSistema] / [fallosSistema]: claves del registro
/// ('vencimiento:123', ver [claveRegistroAvisoWa]).
/// [tieneTelefono]: decide si el aviso tiene número válido
/// (la pantalla pasa su normalizador de siempre).
List<AvisoClasificado> clasificarAvisosWa(
  List<Map<String, dynamic>> avisos, {
  required Set<String> tocados,
  required Set<String> enviadosSistema,
  required Set<String> fallosSistema,
  required bool Function(Map<String, dynamic> aviso) tieneTelefono,
}) {
  return [
    for (final a in avisos)
      AvisoClasificado(
        aviso: a,
        clave: '${a['tipo']}_${a['cliente_id']}',
        estado: _estadoDe(
          a,
          tocados: tocados,
          enviadosSistema: enviadosSistema,
          fallosSistema: fallosSistema,
          tieneTelefono: tieneTelefono,
        ),
      ),
  ];
}

EstadoAvisoWa _estadoDe(
  Map<String, dynamic> a, {
  required Set<String> tocados,
  required Set<String> enviadosSistema,
  required Set<String> fallosSistema,
  required bool Function(Map<String, dynamic> aviso) tieneTelefono,
}) {
  if (tocados.contains('${a['tipo']}_${a['cliente_id']}')) {
    return EstadoAvisoWa.atendido;
  }
  final claveReg = claveRegistroAvisoWa(a);
  if (claveReg != null && enviadosSistema.contains(claveReg)) {
    return EstadoAvisoWa.enviadoSistema;
  }
  if (claveReg != null && fallosSistema.contains(claveReg)) {
    return EstadoAvisoWa.falloActivo;
  }
  if (!tieneTelefono(a)) return EstadoAvisoWa.sinTelefono;
  return EstadoAvisoWa.pendiente;
}

/// Subgrupo de atraso de un aviso «vencido». Sin el dato
/// (`dias_atraso` ausente) el aviso NO se cuela en «1–7
/// días» como pasaba con el 0 por defecto: tiene su propio
/// subgrupo «Sin dato de atraso», para que nada contado
/// quede sin tarjeta ni con una antigüedad inventada.
String grupoAtrasoVencidoWa(Map<String, dynamic> aviso) {
  final d = (aviso['dias_atraso'] as num?)?.toInt();
  if (d == null) return 'sin_dato';
  if (d <= 7) return 'recientes';
  if (d <= 30) return 'viejos';
  return 'graves';
}

/// Texto sin acentos ni mayúsculas para buscar: la
/// búsqueda de la bandeja compara nombre y criterio por
/// esta vía («José» encuentra con «jose»).
String sinAcentosBusquedaWa(String texto) {
  const mapa = {
    'á': 'a', 'à': 'a', 'ä': 'a', 'â': 'a',
    'é': 'e', 'è': 'e', 'ë': 'e', 'ê': 'e',
    'í': 'i', 'ì': 'i', 'ï': 'i', 'î': 'i',
    'ó': 'o', 'ò': 'o', 'ö': 'o', 'ô': 'o',
    'ú': 'u', 'ù': 'u', 'ü': 'u', 'û': 'u',
    'ñ': 'n', 'ç': 'c',
  };
  final buf = StringBuffer();
  for (final ch in texto.toLowerCase().split('')) {
    buf.write(mapa[ch] ?? ch);
  }
  return buf.toString();
}

/// ¿El nombre del aviso coincide con la búsqueda? (ambos
/// lados sin acentos).
bool nombreCoincideBusquedaWa(String nombre, String busqueda) {
  final b = sinAcentosBusquedaWa(busqueda.trim());
  if (b.isEmpty) return true;
  return sinAcentosBusquedaWa(nombre).contains(b);
}
