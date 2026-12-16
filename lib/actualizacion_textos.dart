// lib/actualizacion_textos.dart (Gestion)
// PORTE 1.43 (espec, mapa de archivos): SOLO la parte
// delta de `core/version_app_aviso.dart` de Clientes —
// el predicado unico de la via ligera y los textos de
// banda/ventana cuando hay oferta descargable.
//
// Adaptaciones: el veredicto es el del sistema VER de
// Gestion (`VeredictoVersionGestion`, lib/version_aviso.dart)
// y NO viaja nada de WhatsApp (adaptacion 4: fuera
// `kWhatsAppGymVersion` y el «Pedirla por WhatsApp»; el
// respaldo staff es el ZIP de siempre). Los
// tamanos salen SIEMPRE de la oferta, nunca literales, y
// en la UI se dice «actualizacion ligera», nunca
// «parche» ni «bsdiff» (adaptacion 7).
import 'actualizacion_app.dart';
import 'actualizador_estado.dart';
import 'actualizador_nativo.dart';
import 'version_aviso.dart';

/// Formato de MB de la casa para los textos del
/// actualizador: una cifra decimal con coma.
String mbActualizacion(int bytes) =>
    (bytes / (1024 * 1024)).toStringAsFixed(1).replaceAll('.', ',');

/// 1.44 (H-21): EL formateador de tamaños del
/// actualizador por MAGNITUD — «512 B», «6,7 KB»,
/// «106,8 MB» — porte del de Clientes 1.3 (corrección
/// B1-08). El formato solo-MB pintaba un parche de
/// 7.700 B como «0,0 MB». Los KB van en miles y los MB
/// en binario, como siempre se pintaron los APK. Toda
/// superficie que pinte un tamaño usa ESTE; el solo-MB
/// queda para contextos donde la magnitud ya se sabe
/// que es MB.
String textoTamanoActualizacion(int bytes) {
  if (bytes < 1000) return '$bytes B';
  if (bytes < 1024 * 1024) {
    return '${(bytes / 1000).toStringAsFixed(1).replaceAll('.', ',')} KB';
  }
  return '${(bytes / (1024 * 1024)).toStringAsFixed(1).replaceAll('.', ',')} MB';
}

/// EL predicado (§2.2): ¿la vía ligera está disponible
/// para ESTA instalación con ESTA oferta y ESTE estado
/// local? Exige bloque válido, origen == versionCode
/// instalado, cordura de tamaño (≤75 % del APK), sin
/// descarte por el SHA de este parche y sin un motivo
/// de dispositivo ya registrado. La pre-validación de
/// los bytes (tamaño + SHA del APK propio) corre en el
/// controlador al descargar: si allí falla, el motivo
/// queda persistido y este predicado deja de prometer.
bool esLigeraDisponible(
  OfertaActualizacion oferta,
  EstadoDescarga? estadoLocal, {
  required int versionCodeInstalado,
}) {
  final p = oferta.parche;
  if (p == null) return false;
  if (p.desdeVersionCode != versionCodeInstalado) return false;
  if (!p.dentroDeUmbral(oferta.tamanoBytes)) return false;
  final e = estadoLocal;
  if (e != null) {
    if (e.fase == FaseDescarga.lista) return false;
    if (e.parcheDescartadoSha256 != null &&
        e.parcheDescartadoSha256 == p.sha256) {
      return false;
    }
    if (e.motivoNoLigera != null) return false;
  }
  return true;
}

/// El predicado evaluado contra el disco y el puente,
/// para las superficies que no tienen el estado a mano
/// (banda, ventana, Ajustes). Cualquier fallo de lectura
/// = false: no se promete lo que no se pudo comprobar.
/// A4A-05 (1.49): evaluaciones en vuelo por release,
/// compartidas entre llamadores concurrentes (banda,
/// ventana, Inicio): una sola lectura de disco/puente
/// por release mientras haya una en curso.
final Map<String, Future<bool>> _ligeraEnVuelo = {};

Future<bool> esLigeraDisponibleAhora(OfertaActualizacion oferta) {
  final clave = oferta.releaseId;
  final enVuelo = _ligeraEnVuelo[clave];
  if (enVuelo != null) return enVuelo;
  final futura = _esLigeraDisponibleAhoraSinCompartir(oferta);
  _ligeraEnVuelo[clave] = futura;
  futura.then((_) {
    if (identical(_ligeraEnVuelo[clave], futura)) {
      _ligeraEnVuelo.remove(clave);
    }
  }, onError: (_) {
    if (identical(_ligeraEnVuelo[clave], futura)) {
      _ligeraEnVuelo.remove(clave);
    }
  });
  return futura;
}

Future<bool> _esLigeraDisponibleAhoraSinCompartir(
    OfertaActualizacion oferta) async {
  try {
    final raiz = await ActualizacionesRaiz.raiz();
    final almacen = ActualizacionesRaiz.almacenEn(raiz, oferta.releaseId);
    final estado = await almacen.leerEstado();
    final info = await ActualizadorNativo.instancia.infoInstalada();
    return esLigeraDisponible(
      oferta,
      estado,
      versionCodeInstalado: info?.versionCode ?? 0,
    );
  } catch (_) {
    return false;
  }
}

/// Texto de la banda de Inicio CUANDO hay oferta
/// descargable (corrección N-13): coherente con su
/// botón «Actualizar». El tamaño ligero solo con el
/// predicado en true.
String textoBandaActualizacion(
  VeredictoVersionGestion veredicto,
  OfertaActualizacion oferta, {
  required bool ligera,
}) {
  final version = oferta.version ?? veredicto.ultima ?? 'nueva';
  final parche = oferta.parche;
  if (ligera && parche != null) {
    final t = textoTamanoActualizacion(parche.tamanoBytes);
    if (veredicto.esMinima) {
      return 'Tu versión quedó atrás · actualiza a la '
          '$version ($t)';
    }
    return 'Nueva versión $version disponible · solo $t';
  }
  return 'Ya está la $version lista para descargar '
      '(${mbActualizacion(oferta.tamanoBytes)} MB)';
}

/// Cuerpo de la ventana de actualización descargable:
/// con ligera, los textos del diseño (§3) con las
/// versiones y los tamaños REALES de la oferta; sin
/// ligera, el cuerpo genérico.
String cuerpoVentanaActualizacion(
  VeredictoVersionGestion veredicto,
  OfertaActualizacion oferta, {
  required bool ligera,
}) {
  final parche = oferta.parche;
  if (!ligera || parche == null) {
    // 1.51 · PORTE ACT (pieza 1 de GymCuba 0.6.3, A-01/A-02
    // adaptada): el texto describe el toque real (el botón
    // de esta ventana) y lo que la app hace después; fuera
    // «se descarga sola» (nada se baja sin toque) y fuera
    // la promesa absoluta «no pierdes nada».
    return 'Toca «Actualizar ahora» y la app la descarga '
        'y la comprueba; al final, el instalador te pide '
        'confirmación.';
  }
  final objetivo = oferta.version ?? veredicto.ultima ?? 'nueva';
  final tLigera = textoTamanoActualizacion(parche.tamanoBytes);
  final tCompleta = textoTamanoActualizacion(oferta.tamanoBytes);
  if (veredicto.esMinima) {
    final instalada = veredicto.instalada;
    return 'Tienes la $instalada y ya se trabaja con la $objetivo. '
        'Con la actualización ligera solo bajas $tLigera '
        'y se instala igual.';
  }
  return 'Ya está la $objetivo. Con la actualización ligera '
      'solo bajas $tLigera (en vez de $tCompleta) y '
      'se instala igual que siempre.';
}

/// La etiqueta del botón principal de la ventana con
/// oferta descargable.
String etiquetaBotonVentanaActualizacion(
  OfertaActualizacion oferta, {
  required bool ligera,
}) {
  final parche = oferta.parche;
  if (!ligera || parche == null) return 'Actualizar ahora';
  return 'Actualizar (${textoTamanoActualizacion(parche.tamanoBytes)})';
}
