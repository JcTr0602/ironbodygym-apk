// lib/actualizacion_app.dart (Gestion)
// ACTUALIZADOR (diseño DISENO_ACTUALIZADOR.md §5.3): la
// oferta de actualización descargable que el plano de
// control (Supabase) añade al bundle como clave hermana
// `actualizacion` de `version_app` — SOLO cuando hay una
// release aplicable a esta instalación.
//
// Contrato de tolerancia (§5.3): campos desconocidos se
// ignoran; campos obligatorios corruptos invalidan SOLO
// la oferta de descarga (fromJson devuelve null), nunca
// la app ni el veredicto VER, que sigue mandando con su
// respaldo de siempre (el ZIP). Si la clave viene ausente, no hay
// oferta: jamás se interpreta como «descarga de otra
// parte» (§5.3, invariante 2: el manifiesto manda; el
// anuncio no).
//
// Además de los campos del ejemplo del diseño, el parser
// acepta tres opcionales que el servidor puede añadir
// sin romper clientes viejos:
// - `paquete` y `certificado_sha256`: la identidad que
//   el verificador (§5.6) exige al APK descargado. Si no
//   viajan, el verificador ancla en el paquete y el
//   certificado de la app YA instalada (que es lo que
//   Android va a exigir de todos modos).
// - `estado_release`: 'activa' | 'pausada' | 'revocada'.
//   Es la vía por la que una revocación (§5.4) llega a la
//   app: con 'revocada' la app NO instala ni con el APK
//   verificado en disco. Ausente = desconocido (no se
//   inventa un estado: pausada y revocada solo mandan
//   cuando el servidor las declara).

/// Estado remoto de la release según el manifiesto.
/// «borrador» (Yunque 1.0, E-4): la release existe en
/// el plano de control pero Jc aún no activó su fase;
/// para el cliente es bloqueante como «revocada» —
/// jamás se ofrece, se descarga ni se instala.
enum EstadoReleaseRemoto {
  activa,
  pausada,
  revocada,
  borrador,
  desconocido
}

/// 1.44 (H-19, Paso 0): la forma canónica de un ETag —
/// quita el prefijo débil `W/`, las comillas envolventes
/// y pasa a minúsculas (los ETag de R2 son hex y la
/// comparación de la casa es insensible a mayúsculas).
/// null — y lo que queda vacío tras limpiar — es null.
///
/// Porte del motor de referencia (GymCuba 0.3.5): el
/// manifiesto emite el ETag SIN comillas y el header de
/// R2 lo devuelve CON comillas; comparar en crudo
/// declaraba «objeto cambiado» el 100 % de las veces
/// (la causa raíz del fallo de la 0.3.3 de GymCuba; en
/// Gestión la salvaba el servidor con etag_http, y el
/// cliente no debe depender de eso).
String? normalizarEtag(String? etag) {
  if (etag == null) return null;
  var e = etag.trim();
  if (e.isEmpty) return null;
  if (e.length >= 2 && (e.startsWith('W/') || e.startsWith('w/'))) {
    e = e.substring(2).trim();
  }
  if (e.length >= 2 && e.startsWith('"') && e.endsWith('"')) {
    e = e.substring(1, e.length - 1);
  }
  e = e.trim().toLowerCase();
  return e.isEmpty ? null : e;
}

/// ¿Dos ETag declaran el MISMO objeto? Solo si ambos
/// existen y su forma canónica coincide. Es la ÚNICA
/// comparación de ETag permitida en el actualizador
/// desde la 1.44: nada de `==` en crudo contra un
/// header HTTP ni contra la foto del estado.
bool etagsCoinciden(String? a, String? b) {
  final na = normalizarEtag(a);
  final nb = normalizarEtag(b);
  return na != null && nb != null && na == nb;
}

/// ACTUALIZADOR DELTA (1.3, diseño final §1.4/§2.1): el
/// bloque `parche` de la oferta — la vía ligera de
/// obtención del MISMO APK byte-idéntico. Viaja SOLO
/// cuando el servidor tiene una fila `registrado` para
/// (release ofrecida × versionCode instalado de ESTA
/// instalación); su ausencia no significa nada más que
/// «este salto no tiene parche»: la vía completa manda.
///
/// La identidad del ORIGEN viaja entera (tamaño y huella
/// del APK instalado): la pre-validación (§2.2.4) la
/// exige antes de bajar un solo byte. Parseo con la
/// tolerancia de siempre: un obligatorio corrupto del
/// bloque mata SOLO el bloque, nunca la oferta.
/// A4A-08 (1.49): lectores JSON compartidos por la
/// oferta y el parche — antes copiados campo a campo
/// en ambos fromJson (código de seguridad: solo HTTPS,
/// caducidad, precedencia de ETag). Mismos valores
/// aceptados y rechazados.
final RegExp _reSha256Compartido = RegExp(r'^[0-9a-f]{64}$');

String? _textoDe(Map<String, dynamic> j, String clave) {
  final txt = j[clave]?.toString().trim() ?? '';
  return txt.isEmpty ? null : txt;
}

int? _enteroDe(Map<String, dynamic> j, String clave) {
  final v = j[clave];
  if (v is int) return v;
  if (v is num) return v.toInt();
  return int.tryParse(v?.toString() ?? '');
}

/// Lee el bloque `descarga`: URL solo si es HTTPS,
/// caducidad parseada y ETag del bloque con
/// precedencia sobre el de la raíz ([etagRaiz]).
({String? url, DateTime? expira, String? etag}) _leerDescarga(
    Map<String, dynamic> j, String? etagRaiz) {
  String? url;
  DateTime? expira;
  var etag = etagRaiz;
  final descarga = j['descarga'];
  if (descarga is Map) {
    final d = Map<String, dynamic>.from(descarga);
    final u = d['url']?.toString().trim() ?? '';
    if (u.startsWith('https://')) url = u;
    expira = DateTime.tryParse(d['expira_en']?.toString() ?? '');
    final e = d['etag']?.toString().trim() ?? '';
    if (e.isNotEmpty) etag = e;
  }
  return (url: url, expira: expira, etag: etag);
}

class ParcheOferta {
  /// versionCode del APK de origen (el instalado).
  final int desdeVersionCode;

  /// Tamaño exacto del APK de origen, en bytes.
  final int desdeTamanoBytes;

  /// SHA-256 del APK de origen, en hex minúscula.
  final String desdeSha256;

  /// Tamaño exacto del archivo de parche, en bytes.
  final int tamanoBytes;

  /// SHA-256 del ARCHIVO de parche, en hex minúscula.
  final String sha256;

  /// URL GET prefirmada del parche. Puede faltar: se
  /// renueva junto con la principal antes de pedir
  /// bytes (§1.4: renovación con (release_id,
  /// desde_version_code) devuelve AMBAS URLs).
  final String? urlDescarga;

  /// Instante en que caduca [urlDescarga], si vino.
  final DateTime? urlExpiraEn;

  /// ETag del objeto parche: el parcial del tramo solo
  /// es válido mientras no cambie (§2.5).
  final String? etag;

  /// A4A-12 (1.49): EL umbral de la vía ligera en un
  /// solo sitio — el parche no puede pasar del 75 %
  /// del APK. Textos y controlador llaman aquí.
  bool dentroDeUmbral(int tamanoApk) => tamanoBytes * 4 <= tamanoApk * 3;

  const ParcheOferta({
    required this.desdeVersionCode,
    required this.desdeTamanoBytes,
    required this.desdeSha256,
    required this.tamanoBytes,
    required this.sha256,
    this.urlDescarga,
    this.urlExpiraEn,
    this.etag,
  });

  static final _reSha256 = _reSha256Compartido;

  /// Parsea el bloque `parche`; cualquier obligatorio
  /// corrupto devuelve null (el bloque se descarta y la
  /// oferta sigue viva por la vía completa).
  static ParcheOferta? fromJson(Object? crudo) {
    if (crudo is! Map) return null;
    final j = Map<String, dynamic>.from(crudo);
    String? texto(String clave) => _textoDe(j, clave);
    int? entero(String clave) => _enteroDe(j, clave);

    final desdeCode = entero('desde_version_code');
    final desdeTamano = entero('desde_tamano_bytes');
    final desdeSha = texto('desde_sha256')?.toLowerCase();
    final tamano = entero('tamano_bytes');
    final sha = texto('sha256')?.toLowerCase();
    if (desdeCode == null ||
        desdeCode <= 0 ||
        desdeTamano == null ||
        desdeTamano <= 0 ||
        desdeSha == null ||
        !_reSha256.hasMatch(desdeSha) ||
        tamano == null ||
        tamano <= 0 ||
        sha == null ||
        !_reSha256.hasMatch(sha)) {
      return null;
    }

    // Solo HTTPS, como la URL principal (§5.11).
    final descargaLeida = _leerDescarga(j, texto('etag'));
    final url = descargaLeida.url;
    final expira = descargaLeida.expira;
    final etag = descargaLeida.etag;

    return ParcheOferta(
      desdeVersionCode: desdeCode,
      desdeTamanoBytes: desdeTamano,
      desdeSha256: desdeSha,
      tamanoBytes: tamano,
      sha256: sha,
      urlDescarga: url,
      urlExpiraEn: expira,
      etag: etag,
    );
  }

  Map<String, dynamic> toJson() => {
        'desde_version_code': desdeVersionCode,
        'desde_tamano_bytes': desdeTamanoBytes,
        'desde_sha256': desdeSha256,
        'tamano_bytes': tamanoBytes,
        'sha256': sha256,
        if (etag != null) 'etag': etag,
        'descarga': {
          if (urlDescarga != null) 'url': urlDescarga,
          if (urlExpiraEn != null)
            'expira_en': urlExpiraEn!.toIso8601String(),
          if (etag != null) 'etag': etag,
        },
      };

  /// El mismo parche con otra URL (renovación conjunta
  /// §1.4): la identidad no cambia, solo la credencial.
  ParcheOferta conUrl(String url, {DateTime? expiraEn, String? etag}) {
    return ParcheOferta(
      desdeVersionCode: desdeVersionCode,
      desdeTamanoBytes: desdeTamanoBytes,
      desdeSha256: desdeSha256,
      tamanoBytes: tamanoBytes,
      sha256: sha256,
      urlDescarga: url,
      urlExpiraEn: expiraEn ?? urlExpiraEn,
      etag: etag ?? this.etag,
    );
  }

  /// ¿La URL del parche sigue viva a [ahora]? Sin URL o
  /// sin caducidad declarada, no se da por viva.
  bool urlVivaEn(DateTime ahora) {
    if (urlDescarga == null) return false;
    if (urlExpiraEn == null) return false;
    return urlExpiraEn!.isAfter(ahora);
  }
}

/// La oferta de descarga de una release concreta.
class OfertaActualizacion {
  /// Identidad de la release (UUID del servidor); también
  /// es la identidad del estado local y de la telemetría.
  final String releaseId;

  /// Nombre visible ('1.1.0'); puede faltar si el
  /// servidor solo manda el código.
  final String? version;

  /// versionCode entero de la release. Manda sobre el
  /// nombre visible (§5.2).
  final int versionCode;

  /// Tamaño exacto de la APK en bytes.
  final int tamanoBytes;

  /// SHA-256 completo de la APK, en hex minúscula.
  final String sha256;

  /// true si la release es «obligatoria» bajo la mínima
  /// (obligatoriedad operativa SIN bloqueo, §0/§5.8: la
  /// banda no se descarta y la ventana reaparece en
  /// momentos seguros, pero ninguna función se cierra).
  final bool esObligatoria;

  /// URL GET prefirmada de corta vida. Puede faltar (la
  /// oferta se conoce pero la URL caducó o aún no se
  /// emitió): el descargador la renueva por release_id
  /// antes de pedir bytes (§5.5).
  final String? urlDescarga;

  /// Instante en que caduca [urlDescarga], si vino.
  final DateTime? urlExpiraEn;

  /// ETag de control del objeto: el parcial local solo
  /// es válido mientras el ETag no cambie (§5.5.7).
  final String? etag;

  /// Paquete que el APK debe declarar, si el servidor lo
  /// manda. Si no, manda el de la app instalada.
  final String? paquete;

  /// SHA-256 del certificado firmante esperado, si el
  /// servidor lo manda (lo extrae el pipeline de la APK
  /// final, §5.6: nunca se teclea a mano).
  final String? certificadoSha256;

  /// Estado remoto declarado de la release.
  final EstadoReleaseRemoto estadoRelease;

  /// ACTUALIZADOR DELTA (1.3): el bloque `parche` de la
  /// vía ligera, si el servidor lo ofrece para ESTA
  /// instalación. Los receptores sin aplicador (1.0–1.2)
  /// lo ignoran por el contrato de tolerancia.
  final ParcheOferta? parche;

  /// 1.44 (§D): las novedades de la release que el
  /// servidor publica en `app_releases.notes` y el
  /// manifiesto ya emitía — hasta la 1.43 el cliente ni
  /// las parseaba (excluidas por diseño). Las pinta la
  /// pantalla ANTES de descargar y, guardadas al quedar
  /// la release en `lista`, alimentan el «Qué hay de
  /// nuevo» tras actualizar.
  final String? notes;

  const OfertaActualizacion({
    required this.releaseId,
    required this.versionCode,
    required this.tamanoBytes,
    required this.sha256,
    this.version,
    this.esObligatoria = false,
    this.urlDescarga,
    this.urlExpiraEn,
    this.etag,
    this.paquete,
    this.certificadoSha256,
    this.estadoRelease = EstadoReleaseRemoto.desconocido,
    this.parche,
    this.notes,
  });

  static final _reSha256 = _reSha256Compartido;

  /// Parsea la oferta con tolerancia total: cualquier
  /// obligatorio corrupto (o el mapa entero con forma
  /// inesperada) devuelve null — la oferta se descarta
  /// y la app sigue con el aviso VER de siempre.
  static OfertaActualizacion? fromJson(Object? crudo) {
    if (crudo is! Map) return null;
    final j = Map<String, dynamic>.from(crudo);
    String? texto(String clave) => _textoDe(j, clave);
    int? entero(String clave) => _enteroDe(j, clave);

    final releaseId = texto('release_id');
    final versionCode = entero('version_code');
    final tamano = entero('tamano_bytes');
    final sha = texto('sha256')?.toLowerCase();
    if (releaseId == null ||
        versionCode == null ||
        versionCode <= 0 ||
        tamano == null ||
        tamano <= 0 ||
        sha == null ||
        !_reSha256.hasMatch(sha)) {
      return null;
    }

    // Solo HTTPS (§5.11): una URL de otro esquema no es
    // una oferta válida, pero tampoco tumba el resto de
    // la oferta — simplemente nace sin URL y se renueva.
    final descargaLeida = _leerDescarga(j, texto('etag'));
    final url = descargaLeida.url;
    final expira = descargaLeida.expira;
    final etag = descargaLeida.etag;

    final obligatoriedad =
        texto('obligatoriedad')?.toLowerCase() ?? '';
    final estadoTxt = texto('estado_release')?.toLowerCase();
    final cert = texto('certificado_sha256')?.toLowerCase();

    return OfertaActualizacion(
      releaseId: releaseId,
      version: texto('version'),
      versionCode: versionCode,
      tamanoBytes: tamano,
      sha256: sha,
      esObligatoria:
          obligatoriedad == 'obligatoria' || obligatoriedad == 'minima',
      urlDescarga: url,
      urlExpiraEn: expira,
      etag: etag,
      paquete: texto('paquete'),
      certificadoSha256:
          (cert != null && _reSha256.hasMatch(cert)) ? cert : null,
      estadoRelease: switch (estadoTxt) {
        'activa' => EstadoReleaseRemoto.activa,
        'pausada' => EstadoReleaseRemoto.pausada,
        'revocada' => EstadoReleaseRemoto.revocada,
        'borrador' => EstadoReleaseRemoto.borrador,
        _ => EstadoReleaseRemoto.desconocido,
      },
      // DELTA: un bloque corrupto mata SOLO el bloque
      // (ParcheOferta.fromJson devuelve null), nunca la
      // oferta ni el veredicto.
      parche: ParcheOferta.fromJson(j['parche']),
      // §D: las notas viajan en la raíz del manifiesto
      // (la decisión del servidor las trae de
      // app_releases.notes); texto() ya descarta el
      // vacío.
      notes: texto('notes'),
    );
  }

  Map<String, dynamic> toJson() => {
        'release_id': releaseId,
        if (version != null) 'version': version,
        'version_code': versionCode,
        'tamano_bytes': tamanoBytes,
        'sha256': sha256,
        'obligatoriedad': esObligatoria ? 'obligatoria' : 'recomendada',
        if (paquete != null) 'paquete': paquete,
        if (certificadoSha256 != null)
          'certificado_sha256': certificadoSha256,
        if (estadoRelease != EstadoReleaseRemoto.desconocido)
          'estado_release': estadoRelease.name,
        if (parche != null) 'parche': parche!.toJson(),
        if (notes != null) 'notes': notes,
        'descarga': {
          if (urlDescarga != null) 'url': urlDescarga,
          if (urlExpiraEn != null)
            'expira_en': urlExpiraEn!.toIso8601String(),
          if (etag != null) 'etag': etag,
        },
      };

  /// La misma oferta con otra URL (renovación §5.5): la
  /// identidad de la release no cambia; solo la credencial
  /// temporal de descarga.
  OfertaActualizacion conUrl(String url, {DateTime? expiraEn, String? etag}) {
    return OfertaActualizacion(
      releaseId: releaseId,
      version: version,
      versionCode: versionCode,
      tamanoBytes: tamanoBytes,
      sha256: sha256,
      esObligatoria: esObligatoria,
      urlDescarga: url,
      urlExpiraEn: expiraEn ?? urlExpiraEn,
      etag: etag ?? this.etag,
      paquete: paquete,
      certificadoSha256: certificadoSha256,
      estadoRelease: estadoRelease,
      parche: parche,
      notes: notes,
    );
  }

  /// A4A-19 (1.49): la misma oferta con otro parche —
  /// el ÚNICO sitio que reconstruye la oferta campo a
  /// campo para cambiar el tramo (la renovación lo usa
  /// en vez de repetir la lista entera).
  OfertaActualizacion conParche(ParcheOferta? nuevoParche) {
    return OfertaActualizacion(
      releaseId: releaseId,
      version: version,
      versionCode: versionCode,
      tamanoBytes: tamanoBytes,
      sha256: sha256,
      esObligatoria: esObligatoria,
      urlDescarga: urlDescarga,
      urlExpiraEn: urlExpiraEn,
      etag: etag,
      paquete: paquete,
      certificadoSha256: certificadoSha256,
      estadoRelease: estadoRelease,
      parche: nuevoParche,
      notes: notes,
    );
  }

  /// DELTA (§2.1): la renovación trata la URL del parche
  /// como la principal — se renuevan JUNTAS en la misma
  /// operación ligera del servidor (§1.4). Cualquier lado
  /// ausente en la renovación conserva el que traía.
  OfertaActualizacion conUrlsRenovadas({
    String? url,
    DateTime? expiraEn,
    String? etag,
    String? urlParche,
    DateTime? expiraParcheEn,
    String? etagParche,
  }) {
    var base = this;
    if (url != null) {
      base = base.conUrl(url, expiraEn: expiraEn, etag: etag);
    }
    final p = base.parche;
    if (p != null && urlParche != null) {
      base = base.conParche(
          p.conUrl(urlParche, expiraEn: expiraParcheEn, etag: etagParche));
    }
    return base;
  }

  /// ¿La URL que trae sigue viva a [ahora]? Sin URL o sin
  /// fecha de caducidad declarada, no se da por viva: se
  /// renueva antes de descargar.
  bool urlVivaEn(DateTime ahora) {
    if (urlDescarga == null) return false;
    if (urlExpiraEn == null) return false;
    return urlExpiraEn!.isAfter(ahora);
  }
}
