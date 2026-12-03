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
  if (p.tamanoBytes * 4 > oferta.tamanoBytes * 3) return false;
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
Future<bool> esLigeraDisponibleAhora(OfertaActualizacion oferta) async {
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
  if (ligera) {
    final mb = mbActualizacion(oferta.parche!.tamanoBytes);
    if (veredicto.esMinima) {
      return 'Tu versión quedó atrás · actualiza a la '
          '$version ($mb MB)';
    }
    return 'Nueva versión $version disponible · solo $mb MB';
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
  if (!ligera) {
    return 'Ya puedes bajarla desde la propia app: se descarga '
        'sola, se comprueba y el instalador te pide '
        'confirmación al final. No pierdes nada de lo guardado.';
  }
  final objetivo = oferta.version ?? veredicto.ultima ?? 'nueva';
  final mbLigera = mbActualizacion(oferta.parche!.tamanoBytes);
  final mbCompleta = mbActualizacion(oferta.tamanoBytes);
  if (veredicto.esMinima) {
    final instalada = veredicto.instalada;
    return 'Tienes la $instalada y ya se trabaja con la $objetivo. '
        'Con la actualización ligera solo bajas $mbLigera MB '
        'y se instala igual.';
  }
  return 'Ya está la $objetivo. Con la actualización ligera '
      'solo bajas $mbLigera MB (en vez de $mbCompleta MB) y '
      'se instala igual que siempre.';
}

/// La etiqueta del botón principal de la ventana con
/// oferta descargable.
String etiquetaBotonVentanaActualizacion(
  OfertaActualizacion oferta, {
  required bool ligera,
}) {
  if (!ligera) return 'Actualizar ahora';
  return 'Actualizar (${mbActualizacion(oferta.parche!.tamanoBytes)} MB)';
}
