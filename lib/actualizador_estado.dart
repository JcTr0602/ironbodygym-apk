// lib/actualizador_estado.dart (Gestion)
// ACTUALIZADOR R3 (diseño §5.5): el estado local
// persistente de la descarga. Todo el estado sobrevive
// a la muerte de la app y al reinicio del teléfono: un
// parcial jamás se ofrece como instalable y la
// reanudación no depende de la RAM.
//
// Layout por release:
//   <soporte>/actualizaciones/<release_id>/
//     descarga.apk.part   (bytes parciales)
//     descarga.apk        (solo tras verificar: renombre)
//     estado.json         (escritura atómica tmp+rename)
//
// Reglas de supervivencia (§5.5):
// - El tamaño real del .part y el estado deben
//   coincidir: si el archivo es MÁS largo que el estado
//   (el proceso murió tras escribir y antes de
//   persistir), se trunca al tamaño persistido; si es
//   más corto, el estado baja al tamaño real — el
//   archivo es la verdad de los bytes que existen.
// - Solo se avanza downloaded_bytes tras escribir y
//   hacer flush de un bloque (lo hace el descargador).
// - La URL prefirmada NUNCA se guarda aquí: al reanudar
//   se pide una fresca (§5.5, estado sin credenciales).
import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'actualizacion_app.dart';

/// Fase de la descarga tal como la nombra el diseño.
/// DELTA (1.3): `parcheListo` (parche descargado y con
/// su huella comprobada, esperando la acción visible de
/// aplicar) y `aplicando` (el aplicador nativo está
/// reconstruyendo el APK) cierran la máquina de estados
/// del tramo parche (corrección N-06).
enum FaseDescarga {
  ofrecida,
  descargando,
  pausada,
  verificando,
  lista,
  error,
  revocada,
  parcheListo,
  aplicando,
}

/// La vía por la que se está obteniendo el APK de la
/// release (DELTA §2.5): la completa de siempre o la
/// ligera del parche. El APK final es el mismo,
/// byte-idéntico, por cualquiera de las dos.
enum ViaDescarga { completa, parche }

/// La foto persistida de una descarga (estado.json).
class EstadoDescarga {
  final String releaseId;
  final int versionCode;
  final String? objectEtag;
  final int sizeBytes;
  final int downloadedBytes;
  final String sha256;
  final FaseDescarga fase;
  final bool wifiOnly;
  final int intentos;
  final String? ultimoError;
  final DateTime? actualizadoEn;

  // ── DELTA (1.3, §2.5): el tramo parche ──────────────
  /// Vía elegida para esta release en este teléfono.
  final ViaDescarga via;

  /// Huella del parche aceptado para el tramo (la del
  /// bloque de la oferta cuando la vía se decidió).
  final String? parcheSha256;

  /// Tamaño total del parche aceptado.
  final int parcheSizeBytes;

  /// Bytes del parche ya en disco (parche.bsdiff.part).
  final int parcheDownloadedBytes;

  /// ETag del objeto parche del que es el parcial.
  final String? parcheEtag;

  /// Candado anti-bucle CORREGIDO (corrección 15): el
  /// SHA-256 del parche concreto que esta instalación ya
  /// descartó por un fallo propio de la vía. Solo bloquea
  /// ESE parche: si el servidor lo corrige (otro SHA), la
  /// vía ligera vuelve a ofrecerse.
  final String? parcheDescartadoSha256;

  /// Aplicaciones del parche intentadas (muerte del
  /// proceso incluida). Umbral 2 en la reconciliación
  /// (corrección N-06). Los estados viejos parsean 0.
  final int intentosAplicacion;

  /// 1.51 · PORTE ACT (etapa 2 cura 1 de GymCuba 0.6.3,
  /// adaptada): fallos LIMPIOS del aplicador o de
  /// legibilidad (transitorios: el servicio no arrancó,
  /// el canal no contestó, la ruta del APK salió null un
  /// instante) contra el parche cuyo SHA es
  /// [fallosAplicadorSha256]. El descarte por un motivo
  /// transitorio NO quema el SHA a la primera — eso
  /// convertía un tropiezo del puente en una descarga
  /// completa de ~130 MB —: quema al segundo fallo
  /// limpio seguido contra el MISMO parche. La pareja
  /// contador+SHA viaja junta: sobrevive a
  /// [sinTramoParche] (etapa 3 pieza 3) y solo la
  /// re-adopción de un parche DISTINTO la reinicia.
  /// Los estados viejos parsean 0 / null.
  final int fallosAplicador;

  /// El SHA-256 del parche al que pertenece
  /// [fallosAplicador] (ver su doc).
  final String? fallosAplicadorSha256;

  /// Motivo de dispositivo por el que la vía ligera ya se
  /// rechazó en este teléfono para esta release
  /// (`sha_origen` | `splits` | `no_legible`): lo consulta
  /// el predicado `esLigeraDisponible` para no prometer
  /// «6,6 MB» donde la pre-validación ya falló (N-13).
  final String? motivoNoLigera;

  /// 0.3.3 · M1.3 (P9): la causa de la pausa PERSISTIDA
  /// (`usuario` | `wifi` | `corte` | `ya_en_curso`). El
  /// motivo vivía solo en la telemetría local que nunca
  /// sale del teléfono y la pantalla pintaba «En pausa»
  /// sin decir por qué. Lo escribe el motor en TODO
  /// desenlace de pausa y se limpia al salir de `pausada`.
  /// Los estados viejos parsean null (sin causa conocida:
  /// la pantalla dice «En pausa» a secas).
  final String? motivoPausa;

  /// 0.4.2 · §D: las novedades de la release, persistidas
  /// con el estado para que la pantalla las pinte igual
  /// al reentrar que recién ofrecidas — el mismo texto
  /// antes de descargar y tras instalar.
  final String? notas;

  /// 0.4.2 · §D: el nombre visible de la versión nueva,
  /// para la ruta de la tarjeta héroe sin depender de que
  /// la oferta siga viva en memoria.
  final String? versionNombre;

  const EstadoDescarga({
    required this.releaseId,
    required this.versionCode,
    required this.sizeBytes,
    required this.downloadedBytes,
    required this.sha256,
    required this.fase,
    this.objectEtag,
    this.wifiOnly = true,
    this.intentos = 0,
    this.ultimoError,
    this.actualizadoEn,
    this.via = ViaDescarga.completa,
    this.parcheSha256,
    this.parcheSizeBytes = 0,
    this.parcheDownloadedBytes = 0,
    this.parcheEtag,
    this.parcheDescartadoSha256,
    this.intentosAplicacion = 0,
    this.fallosAplicador = 0,
    this.fallosAplicadorSha256,
    this.motivoNoLigera,
    this.motivoPausa,
    this.notas,
    this.versionNombre,
  });

  /// El estado con el que nace la descarga de una
  /// oferta recién aceptada.
  factory EstadoDescarga.deOferta(OfertaActualizacion oferta) {
    return EstadoDescarga(
      releaseId: oferta.releaseId,
      versionCode: oferta.versionCode,
      objectEtag: oferta.etag,
      sizeBytes: oferta.tamanoBytes,
      downloadedBytes: 0,
      sha256: oferta.sha256,
      fase: FaseDescarga.ofrecida,
      notas: oferta.notes,
      versionNombre: oferta.version,
    );
  }

  EstadoDescarga copyWith({
    int? downloadedBytes,
    FaseDescarga? fase,
    bool? wifiOnly,
    int? intentos,
    String? ultimoError,
    bool limpiarError = false,
    String? objectEtag,
    DateTime? actualizadoEn,
    ViaDescarga? via,
    String? parcheSha256,
    int? parcheSizeBytes,
    int? parcheDownloadedBytes,
    String? parcheEtag,
    String? parcheDescartadoSha256,
    bool limpiarDescarteParche = false,
    int? intentosAplicacion,
    int? fallosAplicador,
    String? fallosAplicadorSha256,
    bool limpiarFallosAplicadorSha256 = false,
    String? motivoNoLigera,
    bool limpiarMotivoNoLigera = false,
    String? motivoPausa,
    bool limpiarMotivoPausa = false,
    String? notas,
    String? versionNombre,
    bool limpiarTramoParche = false,
  }) {
    return EstadoDescarga(
      releaseId: releaseId,
      versionCode: versionCode,
      objectEtag: objectEtag ?? this.objectEtag,
      sizeBytes: sizeBytes,
      downloadedBytes: downloadedBytes ?? this.downloadedBytes,
      sha256: sha256,
      fase: fase ?? this.fase,
      wifiOnly: wifiOnly ?? this.wifiOnly,
      intentos: intentos ?? this.intentos,
      ultimoError: limpiarError ? null : (ultimoError ?? this.ultimoError),
      actualizadoEn: actualizadoEn ?? this.actualizadoEn,
      via: via ?? this.via,
      parcheSha256: limpiarTramoParche
          ? null
          : (parcheSha256 ?? this.parcheSha256),
      parcheSizeBytes:
          limpiarTramoParche ? 0 : (parcheSizeBytes ?? this.parcheSizeBytes),
      parcheDownloadedBytes: limpiarTramoParche
          ? 0
          : (parcheDownloadedBytes ?? this.parcheDownloadedBytes),
      parcheEtag:
          limpiarTramoParche ? null : (parcheEtag ?? this.parcheEtag),
      parcheDescartadoSha256: limpiarDescarteParche
          ? null
          : (parcheDescartadoSha256 ?? this.parcheDescartadoSha256),
      intentosAplicacion: intentosAplicacion ?? this.intentosAplicacion,
      // La pareja contador+SHA NO se toca en
      // limpiarTramoParche: viaja junta y sobrevive a la
      // limpieza del tramo (porte etapa 3 pieza 3).
      fallosAplicador: fallosAplicador ?? this.fallosAplicador,
      fallosAplicadorSha256: limpiarFallosAplicadorSha256
          ? null
          : (fallosAplicadorSha256 ?? this.fallosAplicadorSha256),
      motivoNoLigera: limpiarMotivoNoLigera
          ? null
          : (motivoNoLigera ?? this.motivoNoLigera),
      motivoPausa: limpiarMotivoPausa
          ? null
          : (motivoPausa ?? this.motivoPausa),
      notas: notas ?? this.notas,
      versionNombre: versionNombre ?? this.versionNombre,
    );
  }

  /// DELTA (§2.5, corrección N-04): ¿el tramo parche de
  /// este estado describe al parche de ESTA oferta? Solo
  /// identidad del tramo (huella, tamaño, ETag): un
  /// cambio del bloque parche limpia SOLO el tramo —
  /// jamás la carpeta entera ni el parcial de la vía
  /// completa, y con la fase en `lista` el controlador ni
  /// siquiera consulta esto (lo verificado manda).
  bool coincideConParche(OfertaActualizacion oferta) {
    final p = oferta.parche;
    if (p == null) return parcheSha256 == null;
    if (parcheSha256 != p.sha256) return false;
    if (parcheSizeBytes != p.tamanoBytes) return false;
    if (p.etag != null &&
        parcheEtag != null &&
        !etagsCoinciden(p.etag, parcheEtag)) {
      return false;
    }
    return true;
  }

  /// El estado del tramo parche en cero (tras limpiarlo
  /// o al decidir la vía): los campos de la vía completa
  /// no se tocan. Se construye directo (copyWith no
  /// limpia nulos por diseño).
  EstadoDescarga sinTramoParche() =>
      // A4A-19 (1.49): vía copyWith con la limpieza del
      // tramo — antes se reconstruía a mano campo a
      // campo y un campo nuevo podía perderse en
      // silencio (antecedente F1F-01).
      copyWith(limpiarTramoParche: true);

  /// ¿Este estado describe a ESTA oferta? Si la release,
  /// el hash o el ETag difieren, el parcial no es válido
  /// para la oferta (§5.5.7): hay que descartarlo.
  bool coincideCon(OfertaActualizacion oferta) {
    if (releaseId != oferta.releaseId) return false;
    if (versionCode != oferta.versionCode) return false;
    if (sizeBytes != oferta.tamanoBytes) return false;
    if (sha256 != oferta.sha256) return false;
    final etagOferta = oferta.etag;
    if (etagOferta != null &&
        objectEtag != null &&
        !etagsCoinciden(etagOferta, objectEtag)) {
      return false;
    }
    return true;
  }

  Map<String, dynamic> toJson() => {
        'release_id': releaseId,
        'version_code': versionCode,
        'object_etag': objectEtag,
        'size_bytes': sizeBytes,
        'downloaded_bytes': downloadedBytes,
        'sha256': sha256,
        'estado': fase.name,
        'wifi_only': wifiOnly,
        'intentos': intentos,
        'ultimo_error': ultimoError,
        'actualizado_en': actualizadoEn?.toIso8601String(),
        // DELTA: el tramo parche (los estados viejos no
        // los traen y parsean con los defectos de abajo).
        'via': via.name,
        'parche_sha256': parcheSha256,
        'parche_size_bytes': parcheSizeBytes,
        'parche_downloaded_bytes': parcheDownloadedBytes,
        'parche_etag': parcheEtag,
        'parche_descartado_sha256': parcheDescartadoSha256,
        'intentos_aplicacion': intentosAplicacion,
        // 1.51 · PORTE ACT: la pareja de fallos del
        // aplicador (los estados viejos no la traen y
        // parsean 0 / null, sin migración).
        'fallos_aplicador': fallosAplicador,
        'fallos_aplicador_sha256': fallosAplicadorSha256,
        'motivo_no_ligera': motivoNoLigera,
        // 0.3.3 · M1.3: la causa de la pausa (los estados
        // viejos no la traen y parsean null).
        'motivo_pausa': motivoPausa,
        // 0.4.2 · §D: novedades persistidas (los estados
        // viejos no las traen y parsean null).
        'notas': notas,
        'version_nombre': versionNombre,
      };

  /// Parseo tolerante: un estado ilegible devuelve null
  /// y la descarga se trata como inexistente (nunca se
  /// instala nada desde un estado que no se puede leer).
  static EstadoDescarga? fromJson(Object? crudo) {
    if (crudo is! Map) return null;
    final j = Map<String, dynamic>.from(crudo);
    int? entero(String k) {
      final v = j[k];
      if (v is int) return v;
      if (v is num) return v.toInt();
      return int.tryParse(v?.toString() ?? '');
    }

    final releaseId = j['release_id']?.toString() ?? '';
    final sha = j['sha256']?.toString() ?? '';
    final versionCode = entero('version_code');
    final size = entero('size_bytes');
    final downloaded = entero('downloaded_bytes');
    // 1.50 (A4A-35): validación de RANGOS — un JSON con
    // size_bytes 0 o negativo, o downloaded_bytes fuera
    // de [0, size], parseaba como estado válido y la
    // pasada lo daba por completo (`leerBytes >= total`)
    // con cero bytes reales: «completa» sin descargar
    // nada. Fuera de rango = estado ilegible (null), como
    // cualquier otro campo inválido. El tramo parche se
    // valida con la misma regla cuando declara tamaño.
    final parcheSizePre = entero('parche_size_bytes') ?? 0;
    final parcheDownPre = entero('parche_downloaded_bytes') ?? 0;
    if (releaseId.isEmpty ||
        sha.isEmpty ||
        versionCode == null ||
        size == null ||
        downloaded == null ||
        size <= 0 ||
        downloaded < 0 ||
        downloaded > size ||
        parcheSizePre < 0 ||
        parcheDownPre < 0 ||
        (parcheSizePre > 0 && parcheDownPre > parcheSizePre)) {
      return null;
    }
    final faseTxt = j['estado']?.toString() ?? '';
    final fase = FaseDescarga.values.firstWhere(
      (f) => f.name == faseTxt,
      orElse: () => FaseDescarga.error,
    );
    final viaTxt = j['via']?.toString() ?? '';
    return EstadoDescarga(
      releaseId: releaseId,
      versionCode: versionCode,
      objectEtag: j['object_etag']?.toString(),
      sizeBytes: size,
      downloadedBytes: downloaded,
      sha256: sha,
      fase: fase,
      wifiOnly: j['wifi_only'] != false,
      intentos: entero('intentos') ?? 0,
      ultimoError: j['ultimo_error']?.toString(),
      actualizadoEn: DateTime.tryParse(j['actualizado_en']?.toString() ?? ''),
      // DELTA: defectos seguros para estados anteriores
      // a la 1.3 (sin tramo, vía completa, 0 intentos de
      // aplicación): parsean igual y el flujo de siempre
      // los gobierna.
      via: viaTxt == 'parche' ? ViaDescarga.parche : ViaDescarga.completa,
      parcheSha256: j['parche_sha256']?.toString(),
      parcheSizeBytes: entero('parche_size_bytes') ?? 0,
      parcheDownloadedBytes: entero('parche_downloaded_bytes') ?? 0,
      parcheEtag: j['parche_etag']?.toString(),
      parcheDescartadoSha256: j['parche_descartado_sha256']?.toString(),
      intentosAplicacion: entero('intentos_aplicacion') ?? 0,
      fallosAplicador: entero('fallos_aplicador') ?? 0,
      fallosAplicadorSha256: j['fallos_aplicador_sha256']?.toString(),
      motivoNoLigera: j['motivo_no_ligera']?.toString(),
      motivoPausa: j['motivo_pausa']?.toString(),
      notas: j['notas']?.toString(),
      versionNombre: j['version_nombre']?.toString(),
    );
  }
}

/// El almacén de UNA release: su carpeta, su estado y
/// sus archivos. Las operaciones de disco son las
/// mínimas y todas seguras ante muerte del proceso.
class AlmacenActualizacion {
  AlmacenActualizacion(this.directorio);

  /// <soporte>/actualizaciones/<release_id>/
  final Directory directorio;

  File get parcial => File(p.join(directorio.path, 'descarga.apk.part'));
  File get definitivo => File(p.join(directorio.path, 'descarga.apk'));

  // DELTA (§2.5, corrección N-01): el tramo parche vive
  // en archivos SEPARADOS — el aplicador escribe SOLO
  // `reconstruido.apk.tmp` y el descargador de la vía
  // completa SOLO `descarga.apk.part`: jamás comparten
  // nombre, y el parcial de la completa sobrevive
  // intacto a cualquier intento de parche.
  File get parcheParcial =>
      File(p.join(directorio.path, 'parche.bsdiff.part'));
  File get parcheCompleto => File(p.join(directorio.path, 'parche.bsdiff'));
  File get reconstruido =>
      File(p.join(directorio.path, 'reconstruido.apk.tmp'));

  File get _estadoFile => File(p.join(directorio.path, 'estado.json'));
  File get _estadoTmp => File(p.join(directorio.path, 'estado.json.tmp'));

  Future<void> asegurar() async {
    await directorio.create(recursive: true);
  }

  /// Lee el estado persistido; null si no hay o está
  /// ilegible.
  Future<EstadoDescarga?> leerEstado() async {
    try {
      if (!await _estadoFile.exists()) return null;
      final texto = await _estadoFile.readAsString();
      return EstadoDescarga.fromJson(jsonDecode(texto));
    } catch (_) {
      return null;
    }
  }

  /// Escritura atómica: temporal + rename. Un corte a
  /// mitad deja el estado anterior intacto (o el
  /// temporal huérfano, que la próxima escritura pisa).
  /// F1F-10: devuelve el estado TAL CUAL quedó en disco
  /// (con el sello `actualizadoEn` renovado), para que la
  /// foto en memoria que propagan motor e híbrido no
  /// envejezca durante una pasada larga.
  Future<EstadoDescarga> guardarEstado(EstadoDescarga estado) async {
    await asegurar();
    // 1.44 (H-08): el sello se renueva en CADA escritura.
    // Hasta la 1.43 era `??`: tras la primera escritura el
    // campo ya nunca era null y copyWith lo arrastraba —
    // `actualizado_en` en disco jamás reflejaba la última
    // actualización y la frescura que lee la pantalla
    // (§D) mentía con la fecha de la PRIMERA pasada.
    final conSello =
        estado.copyWith(actualizadoEn: DateTime.now().toUtc());
    await _estadoTmp.writeAsString(jsonEncode(conSello.toJson()),
        flush: true);
    await _estadoTmp.rename(_estadoFile.path);
    return conSello;
  }

  /// Reconcilia el estado con el archivo real tras un
  /// arranque (muerte del proceso, reinicio): aplica la
  /// regla de §5.5 y devuelve el estado corregido (y lo
  /// persiste si cambió). Sin parcial, los bytes
  /// descargados son 0.
  Future<EstadoDescarga> reconciliar(EstadoDescarga estado) async {
    await asegurar();
    var bytes = 0;
    if (await parcial.exists()) {
      bytes = await parcial.length();
      if (bytes > estado.downloadedBytes) {
        // El proceso murió tras escribir y antes de
        // persistir: se trunca a lo persistido, que es
        // lo único verificado como escrito con flush.
        final raf = await parcial.open(mode: FileMode.writeOnlyAppend);
        try {
          await raf.truncate(estado.downloadedBytes);
        } finally {
          await raf.close();
        }
        bytes = estado.downloadedBytes;
      }
    } else if (await definitivo.exists()) {
      // El promovido manda en cualquier fase: es la
      // ventana de muerte A-03 (promover → morir antes
      // de persistir la fase) — la reanudación adopta
      // sus bytes y la verificación §5.6 decide antes
      // de instalar nada. Una compuerta de fase aquí
      // se probó en la 1.47 (G147-05) y se RETIRÓ: rompía
      // ese rescate (A-03/r9) y obligaba a re-descargar
      // el APK entero tras la muerte en la ventana. El
      // rescate F-27 de la 1.47 vive en `refrescar()`
      // del controlador, anclado en la huella.
      bytes = await definitivo.length();
    }
    var salida = estado;
    if (bytes != estado.downloadedBytes) {
      salida = estado.copyWith(downloadedBytes: bytes);
      await guardarEstado(salida);
    }
    // 1.50 (A4A-28): una fase TERMINAL sin su archivo es
    // un fantasma — `lista` (o `verificando` sin parcial
    // ni definitivo) ofrecía «Instalar» sobre un archivo
    // ido. Se degrada a `ofrecida` sin bytes: la oferta
    // se vuelve a descargar desde cero. `verificando`
    // CON parcial no se toca: su verificación sigue.
    if ((salida.fase == FaseDescarga.lista ||
            salida.fase == FaseDescarga.verificando) &&
        !await definitivo.exists() &&
        (salida.fase == FaseDescarga.lista ||
            !await parcial.exists())) {
      final degradado = salida.copyWith(
        fase: FaseDescarga.ofrecida,
        downloadedBytes: 0,
        limpiarError: true,
      );
      await guardarEstado(degradado);
      return degradado;
    }
    return salida;
  }

  /// Promueve el parcial verificado a definitivo. Solo
  /// lo llama el verificador tras pasar TODAS las
  /// comprobaciones (§5.6).
  ///
  /// DELTA (corrección N-01): con [origen] =
  /// [reconstruido] promueve el APK que escribió el
  /// aplicador por la vía parche, tras la MISMA
  /// verificación exacta. Sin origen, el comportamiento
  /// de la vía completa no cambia.
  Future<void> promoverADefinitivo({File? origen}) async {
    final fuente = origen ?? parcial;
    if (await definitivo.exists()) await definitivo.delete();
    await fuente.rename(definitivo.path);
  }

  /// DELTA: la reconciliación del tramo parche, con la
  /// misma regla de §5.5 que la del parcial completo: el
  /// archivo es la verdad de los bytes que existen.
  Future<EstadoDescarga> reconciliarParche(EstadoDescarga estado) async {
    await asegurar();
    var bytes = 0;
    if (await parcheParcial.exists()) {
      bytes = await parcheParcial.length();
      if (bytes > estado.parcheDownloadedBytes) {
        final raf =
            await parcheParcial.open(mode: FileMode.writeOnlyAppend);
        try {
          await raf.truncate(estado.parcheDownloadedBytes);
        } finally {
          await raf.close();
        }
        bytes = estado.parcheDownloadedBytes;
      }
    } else if (await parcheCompleto.exists()) {
      // Como en la vía completa: el parche promovido
      // manda en cualquier fase (ventana de muerte
      // A-03: la reanudación lo verifica contra la
      // oferta y llega a `parcheListo` sin borrarlo).
      // La compuerta de fase probada en la 1.47 se
      // retiró por romper ese rescate; el rescate
      // F-27 anclado en la huella persistida vive en
      // `refrescar()` del controlador.
      bytes = await parcheCompleto.length();
    }
    var salida = estado;
    if (bytes != estado.parcheDownloadedBytes) {
      salida = estado.copyWith(parcheDownloadedBytes: bytes);
      await guardarEstado(salida);
    }
    // 1.50 (A4A-28): ídem tramo parche — `parcheListo`
    // sin parcheCompleto (y sin parcial que lo
    // reconstruya) degrada a `ofrecida`.
    if (salida.fase == FaseDescarga.parcheListo &&
        !await parcheCompleto.exists() &&
        !await parcheParcial.exists()) {
      final degradado = salida.copyWith(
        fase: FaseDescarga.ofrecida,
        parcheDownloadedBytes: 0,
        limpiarError: true,
      );
      await guardarEstado(degradado);
      return degradado;
    }
    return salida;
  }

  /// DELTA (corrección N-04): borra SOLO el tramo parche
  /// (parcial, completo y reconstruido a medias). El
  /// parcial de la vía completa, el definitivo y el
  /// estado quedan intactos.
  Future<void> limpiarTramoParche() async {
    for (final f in [parcheParcial, parcheCompleto, reconstruido]) {
      try {
        if (await f.exists()) await f.delete();
      } catch (_) {
        // Un archivo que no se puede borrar ahora lo
        // pisará la próxima pasada del tramo; jamás se
        // toca nada fuera del tramo por este camino.
      }
    }
  }

  /// DELTA: el parche parcial ya completo y con su
  /// huella comprobada pasa a `parche.bsdiff` (su nombre
  /// de reposo hasta que el aplicador lo consuma).
  Future<void> promoverParcheACompleto() async {
    if (await parcheCompleto.exists()) await parcheCompleto.delete();
    await parcheParcial.rename(parcheCompleto.path);
  }

  /// Descarta la release entera (sustituida por una
  /// superior, revocada o instalada): la carpeta deja
  /// de existir.
  Future<void> descartar() async {
    if (await directorio.exists()) {
      await directorio.delete(recursive: true);
    }
  }
}

/// La raíz del actualizador y las operaciones entre
/// releases.
abstract final class ActualizacionesRaiz {
  /// A4A-03 (1.49): la raíz resuelta se cachea como
  /// futuro en vuelo (una sola llamada al canal por
  /// proceso); si la resolución falla, la caché se
  /// limpia para que el siguiente intento reintente.
  static Future<Directory>? _raizCache;

  /// Solo para tests: olvida la raíz cacheada.
  static void reiniciarCacheRaizParaTests() => _raizCache = null;

  static final RegExp _reNoSeguro = RegExp(r'[^A-Za-z0-9_-]');

  /// <application-support>/actualizaciones — privado de
  /// la app, fuera de la BD y de la caché de imágenes.
  static Future<Directory> raiz() {
    final cache = _raizCache;
    if (cache != null) return cache;
    final futura = () async {
      final soporte = await getApplicationSupportDirectory();
      return Directory(p.join(soporte.path, 'actualizaciones'));
    }();
    _raizCache = futura;
    futura.then((_) {}, onError: (_) {
      if (identical(_raizCache, futura)) _raizCache = null;
    });
    return futura;
  }

  static AlmacenActualizacion almacenEn(Directory raiz, String releaseId) {
    // El release_id viene del servidor (UUID); se
    // sanea cualquier carácter que pudiera escapar de
    // la raíz antes de usarlo como nombre de carpeta:
    // solo [A-Za-z0-9_-] sobrevive (ni separadores ni
    // puntos: el nombre resultante es siempre UN
    // componente inocuo).
    var seguro = releaseId.replaceAll(_reNoSeguro, '_');
    if (seguro.isEmpty) seguro = 'release';
    return AlmacenActualizacion(Directory(p.join(raiz.path, seguro)));
  }

  /// Las releases con carpeta en disco (para descartar
  /// las viejas al llegar una superior aplicable).
  static Future<List<String>> releasesEnDisco(Directory raiz) async {
    if (!await raiz.exists()) return const [];
    final nombres = <String>[];
    await for (final e in raiz.list()) {
      if (e is Directory) nombres.add(p.basename(e.path));
    }
    return nombres;
  }

  /// Descarta las carpetas de TODAS las releases menos
  /// [conservar] (§5.5: al aparecer una release superior
  /// aplicable, el parcial de la vieja se descarta).
  static Future<void> descartarOtras(
      Directory raiz, String conservar) async {
    // La carpeta conservada se calcula UNA vez fuera
    // del bucle (A4A-03).
    final conservada = almacenEn(raiz, conservar);
    for (final nombre in await releasesEnDisco(raiz)) {
      final almacen = almacenEn(raiz, nombre);
      // La carpeta en disco lleva el id saneado; se
      // compara contra el saneado de la que se conserva.
      if (almacen.directorio.path != conservada.directorio.path) {
        await almacen.descartar();
      }
    }
  }

  /// DELTA (corrección N-07): descarta TODAS las
  /// carpetas — cuando lo instalado ya alcanza la oferta
  /// no queda nada que conservar en disco.
  static Future<void> descartarTodas(Directory raiz) async {
    for (final nombre in await releasesEnDisco(raiz)) {
      await almacenEn(raiz, nombre).descartar();
    }
  }
}
