import 'dart:io';

import 'package:flutter/material.dart';

import '../fotos.dart';

/// 1.49 (A8b-08 + A8c-16 + A8d-12): resolución de la foto de
/// un suplemento en UN solo widget. Antes cada pantalla
/// (pomo de Servicios, pomo de Admin, mini del catálogo,
/// foto de tarjeta, banda de venta, extracto de compras…)
/// copiaba el mismo patrón —future en initState y
/// re-resolución en didUpdateWidget si cambian
/// id/foto_local/foto_storage— y las copias ya divergían.
/// Aquí vive el patrón; cada pantalla aporta solo su
/// PRESENTACIÓN (tamaño, placeholder, fundido) vía [builder],
/// que recibe el archivo resuelto (o null) y el estado de
/// la conexión del future, como el FutureBuilder de antes.
class FotoResueltaSuplemento extends StatefulWidget {
  final Map<String, dynamic> sup;
  final Widget Function(BuildContext context, File? archivo,
      ConnectionState estado, Object? error) builder;

  const FotoResueltaSuplemento({
    super.key,
    required this.sup,
    required this.builder,
  });

  @override
  State<FotoResueltaSuplemento> createState() =>
      _FotoResueltaSuplementoState();
}

class _FotoResueltaSuplementoState
    extends State<FotoResueltaSuplemento> {
  late Future<File?> _futura;
  // 1.50 A8c-33: el archivo del último intento — si quedó en
  // null (fallo de red al bajarla), un mapa NUEVO del mismo
  // suplemento reintenta la resolución al recargar el
  // catálogo; si la foto cargó bien, no se reintenta.
  File? _archivo;

  void _lanzar() {
    _futura = resolverFotoSuplemento(widget.sup).then((f) {
      _archivo = f;
      return f;
    });
  }

  @override
  void initState() {
    super.initState();
    _lanzar();
  }

  @override
  void didUpdateWidget(covariant FotoResueltaSuplemento oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.sup['id'] != widget.sup['id'] ||
        oldWidget.sup['foto_local'] != widget.sup['foto_local'] ||
        oldWidget.sup['foto_storage'] != widget.sup['foto_storage'] ||
        // 1.50 A8c-33: reintento tras fallo previo cuando
        // llega un mapa nuevo (recarga del catálogo).
        (_archivo == null && !identical(oldWidget.sup, widget.sup))) {
      _lanzar();
    }
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<File?>(
      future: _futura,
      builder: (ctx, snap) => widget.builder(
          ctx, snap.data, snap.connectionState, snap.error),
    );
  }
}
