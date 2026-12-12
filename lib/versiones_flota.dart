/// VER-6 (panel «Versiones de las apps»): funciones puras
/// de la FLOTA de clientes — conteos por versión, filtro
/// y afectados por una mínima — sobre la foto que
/// AccesoAppCache ya baja del servidor (la RPC
/// listar_accesos_clientes trae ultima_app_version y
/// ultimo_acceso_en de cada cliente). Sin Flutter ni red:
/// la pantalla solo pinta lo que aquí se calcula.
library;

import 'acceso_app_cache.dart';
import 'version_aviso.dart';

/// La clave de versión de un cliente para contar/filtrar:
/// su versión registrada sin +build, o null si no tiene
/// ninguna registrada (o es ilegible: no se juzga, se
/// agrupa con «sin registrar» a efectos del panel).
String? versionFlotaDe(AccesoCliente a) {
  final v = (a.ultimaAppVersion ?? '').trim().split('+').first.trim();
  if (v.isEmpty || !esVersionJuzgable(v)) return null;
  return v;
}

/// Conteos por versión registrada, ordenados de mayor a
/// menor conteo (y por versión descendente en empate).
/// Los clientes sin versión registrada NO entran aquí:
/// su conteo va aparte en [sinVersionRegistrada].
List<({String version, int clientes})> conteoPorVersion(
    List<AccesoCliente> flota) {
  final conteo = <String, int>{};
  for (final a in flota) {
    final v = versionFlotaDe(a);
    if (v != null) conteo[v] = (conteo[v] ?? 0) + 1;
  }
  final out = [
    for (final e in conteo.entries) (version: e.key, clientes: e.value),
  ];
  out.sort((x, y) {
    final c = y.clientes.compareTo(x.clientes);
    if (c != 0) return c;
    return (compararVersionesEstricto(y.version, x.version) ?? 0);
  });
  return out;
}

/// Cuántos de la flota no tienen versión registrada (o
/// la tienen ilegible): son los que un anuncio dirigido
/// por versión NUNCA alcanza (solo reciben los de
/// «todas»), y el panel lo dice en voz alta.
int sinVersionRegistrada(List<AccesoCliente> flota) =>
    flota.where((a) => versionFlotaDe(a) == null).length;

/// Filtra la flota por texto (nombre o teléfono) y por
/// versión: [version] null = todas; '' = solo los sin
/// registrar; otro valor = esa versión exacta.
List<AccesoCliente> filtrarFlota(
  List<AccesoCliente> flota, {
  String texto = '',
  String? version,
}) {
  final t = texto.trim().toLowerCase();
  final out = <AccesoCliente>[];
  for (final a in flota) {
    // A4A-06: versionFlotaDe(a) una sola vez por cliente.
    final v = versionFlotaDe(a);
    final pasaVersion =
        version == null || (version.isEmpty ? v == null : v == version);
    if (!pasaVersion) continue;
    if (t.isNotEmpty &&
        !a.nombre.toLowerCase().contains(t) &&
        !a.telefono.contains(t)) {
      continue;
    }
    out.add(a);
  }
  return out;
}

/// Los clientes AFECTADOS si la mínima de Clientes se
/// fija en [minima]: los que tienen versión registrada
/// juzgable por debajo. Los sin registrar no se cuentan
/// (no se sabe su versión: no se afirma lo que no se
/// sabe). Lista vacía si la mínima no es juzgable.
List<AccesoCliente> afectadosPorMinima(
    List<AccesoCliente> flota, String minima) {
  if (!esVersionJuzgable(minima)) return const [];
  final out = <AccesoCliente>[];
  for (final a in flota) {
    final v = versionFlotaDe(a);
    if (v != null && compararVersionesEstricto(v, minima)! < 0) {
      out.add(a);
    }
  }
  return out;
}
