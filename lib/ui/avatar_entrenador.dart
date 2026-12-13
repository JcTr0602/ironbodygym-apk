/// 1.25 T83: el avatar del entrenador con su foto de
/// usuario APK (`usuarios/<username>.jpg` en Storage,
/// vía FotoCache). La identidad visual es el NOMBRE
/// visible: el mapa nombre→username sale del meta
/// `usuarios_apk` y se carga una sola vez. Sin foto (o
/// sin usuario que case), la inicial con el color del
/// entrenador — el mismo color de sus chips de turno.
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';

import '../app_log.dart';
import '../fotos.dart';
import '../localdb.dart';
import 'componentes.dart';
import '../turnos_resolucion.dart';
import 'diseno.dart';
import 'turnos_calendario.dart' show colorChipEntrenador;

class AvatarEntrenador extends StatefulWidget {
  final String nombre;
  final double tamano;

  const AvatarEntrenador(
      {super.key, required this.nombre, this.tamano = 28});

  static Future<Map<String, String>>? _mapaFut;

  /// Mapa nombre visible (normalizado) → username.
  static Future<Map<String, String>> _mapa() {
    return _mapaFut ??= () async {
      final mapa = <String, String>{};
      try {
        final raw = await LocalDb.instance.getMeta('usuarios_apk');
        if (raw != null && raw.isNotEmpty) {
          for (final u in jsonDecode(raw) as List) {
            // 1.36 H-C1 (136-377): la entrada malformada se
            // SALTA, no aborta el mapa entero (el cast de
            // una fila mala lanzaba y el catch externo
            // dejaba sin avatar a todos los demás).
            try {
              final m = Map<String, dynamic>.from(u as Map);
              final nom = '${m['nombre'] ?? ''}'.trim();
              final user = '${m['username'] ?? ''}'.trim();
              if (nom.isNotEmpty && user.isNotEmpty) {
                mapa[normalizarNombreTurno(nom)] = user;
              }
            } catch (_) {
              continue;
            }
          }
        }
      } catch (_) {}
      // 1.36 H-B1 (136-376): un mapa vacío (la carga falló
      // o el meta aún no bajó) NO se cachea — el próximo
      // avatar lo reintenta; y al cambiar los usuarios el
      // mapa se refresca en vez de quedar fósil.
      if (mapa.isEmpty) _mapaFut = null;
      return mapa;
    }();
  }

  /// 136-376: punto de refresco al cambiar los usuarios.
  static void invalidarMapa() => _mapaFut = null;

  @override
  State<AvatarEntrenador> createState() => _AvatarEntrenadorState();
}

/// 1.34 Campo 2 (P-4): la resolución (mapa de usuarios +
/// foto en caché) vive en el State y se hace una vez por
/// nombre — antes el build creaba DOS futuros nuevos en
/// cada reconstrucción (mapa + disco por avatar).
class _AvatarEntrenadorState extends State<AvatarEntrenador> {
  File? _foto;
  int _gen = 0;
  // 1.50 (A9f-23): la foto asignada falló al decodificar —
  // solo ENTONCES se pinta la inicial sobre el círculo.
  bool _fotoFallo = false;

  @override
  void initState() {
    super.initState();
    _resolver();
  }

  @override
  void didUpdateWidget(AvatarEntrenador old) {
    super.didUpdateWidget(old);
    if (old.nombre != widget.nombre) {
      _foto = null;
      _fotoFallo = false;
      _resolver();
    }
  }

  Future<void> _resolver() async {
    final gen = ++_gen;
    final nombre = widget.nombre;
    // 1.49 (A9f-24): contención — un fallo de disco al
    // buscar la foto ya no escapa como error asíncrono sin
    // log: el avatar se queda con su respaldo (la inicial)
    // y el fallo queda registrado.
    try {
      final mapa = await AvatarEntrenador._mapa();
      final user = mapa[normalizarNombreTurno(nombre)];
      if (user == null) return;
      final f = await FotoCache.instance
          .enCache('usuarios/${user.toLowerCase()}.jpg');
      if (f == null || !mounted || gen != _gen) return;
      setState(() {
        _foto = f;
        _fotoFallo = false;
      });
    } catch (e) {
      AppLog.error('avatar_entrenador', 'resolver_fallo', d: '$e');
    }
  }

  @override
  Widget build(BuildContext context) {
    final nombre = widget.nombre;
    final tamano = widget.tamano;
    final inicial = nombre.trim().isEmpty
        ? '?'
        : nombre.trim()[0].toUpperCase();
    // 1.49 (A9f-06): el color del chip se resuelve UNA vez
    // por build (antes 4 llamadas) y el respaldo solo se
    // construye cuando no hay foto que pintar.
    final color = colorChipEntrenador(nombre);
    // 1.36 H-B1 (136-381): el respaldo lleva EL MISMO
    // borde que la rama con foto (mismo aro, mismo radio
    // útil) — el avatar no cambia de silueta al cargar.
    final borde = BoxDecoration(
      shape: BoxShape.circle,
      border: Border.all(color: color, width: 1.6),
    );
    final f = _foto;
    final respaldo = f == null
        ? Container(
            decoration: borde,
            child: CircleAvatar(
              radius: tamano / 2 - 1.6,
              backgroundColor: color.withValues(alpha: 0.18),
              child: Text(
                inicial,
                style: TextStyle(
                  color: color,
                  fontWeight: FontWeight.bold,
                  fontSize: tamano * 0.42,
                ),
              ),
            ),
          )
        : null;
    final Widget contenido = f == null
        ? KeyedSubtree(
            key: const ValueKey('avatar-respaldo'), child: respaldo!)
        : KeyedSubtree(
            key: const ValueKey('avatar-foto'),
            child: Container(
              decoration: borde,
              child: CircleAvatar(
                radius: tamano / 2 - 1.6,
                // 1.34 Campo 2 (P-1): decodificación acotada
                // al tamaño del avatar.
                backgroundImage: providerFotoAcotada(FileImage(f),
                    ancho: (tamano *
                            MediaQuery.devicePixelRatioOf(context) *
                            2)
                        .round()),
                backgroundColor: AppColores.borde(context),
                // 1.36 H-C1 (136-384): la inicial vive como
                // child — si la imagen falla al decodificar,
                // el círculo enseña la inicial en vez de
                // quedar plano y vacío.
                // 1.50 (A9f-23): pero SOLO ante ese fallo —
                // antes la inicial se pintaba SIEMPRE encima
                // de la foto, también cuando decodificaba
                // bien. El error marca el estado y el child
                // aparece; sin error, child nulo.
                onBackgroundImageError: (_, __) {
                  if (mounted && !_fotoFallo) {
                    setState(() => _fotoFallo = true);
                  }
                },
                child: _fotoFallo
                    ? Text(
                        inicial,
                        style: TextStyle(
                          color: color,
                          fontWeight: FontWeight.bold,
                          fontSize: tamano * 0.42,
                        ),
                      )
                    : null,
              ),
            ),
          );
    // 1.36 H-B1 (136-385): la foto FUNDE al llegar
    // (fundido corto; instantáneo con «reducir movimiento»).
    // F2F-11 (106-24): la identidad se ANUNCIA con el nombre
    // completo: dos entrenadores con la misma inicial solo se
    // distinguían por el color, y el lector de pantalla no
    // recibía nombre alguno.
    return Semantics(
      label: nombre.trim().isEmpty ? 'Entrenador' : nombre.trim(),
      image: true,
      child: AnimatedSwitcher(
        duration: MediaQuery.of(context).disableAnimations
            ? Duration.zero
            : AppMovimiento.corta,
        child: contenido,
      ),
    );
  }
}
