// lib/ui/ficha_que_falta.dart
// 1.28 (M4-B4): «qué le falta» a este cliente, en una línea
// de pendientes ACCIONABLES bajo la cabecera de su ficha:
// sin foto · teléfono no válido · sin acceso a la app ·
// sin medición en 60 días. Cada chip lleva a la acción que
// lo resuelve (cambiar la foto, editar, la sección de
// acceso, Progreso). Hoy cada hueco vive en su sección y
// se descubre tarde (el PIN que viajó al número equivocado
// de A8 nació de un dato que nadie vio raro).
//
// Honestidad ante todo: un pendiente solo se afirma con el
// dato VERIFICADO. El acceso se lee del caché de accesos
// (solo el dueño puede cargarlo); mientras no está
// verificado, ese pendiente NO se pinta — la sección
// «Acceso App» de abajo es la que dice la verdad en vivo.
// El widget tiene estado propio (patrón de la ficha
// perezosa): verifica el acceso por su cuenta y se repinta
// solo, sin reconstruir la pantalla entera.
import 'package:flutter/material.dart';

import '../acceso_app_cache.dart';
import '../auth.dart';
import '../tiempo.dart';
import 'diseno.dart';

/// Pendientes posibles de la ficha (B4).
enum PendienteFicha {
  sinFoto,
  telefonoInvalido,
  sinAccesoApp,
  sinMedicionReciente,
}

/// PURO: los pendientes de un cliente según los datos que
/// la ficha ya conoce. [tieneAccesoApp] null = no
/// verificado: el pendiente de acceso NO se afirma.
/// [tieneFoto] también es nullable desde la 1.29 (FB-04 ·
/// D-B1-03) con la MISMA regla: null = aún no verificado y
/// el pendiente «sin foto» NO se afirma — antes la ficha
/// pasaba solo «hay archivo local en memoria» y un cliente
/// con foto registrada en el servidor pero sin descargar en
/// este teléfono salía marcado «Sin foto» por error.
/// [ultimaMedicionEn] null = nunca se midió: también es
/// pendiente. La ventana son 60 días de CALENDARIO (la
/// comparación se hace por días UTC, sin que el cambio de
/// hora robe o regale un día).
List<PendienteFicha> pendientesDeFicha({
  required bool? tieneFoto,
  required bool telefonoValido,
  required bool? tieneAccesoApp,
  required DateTime? ultimaMedicionEn,
  required DateTime hoy,
  int diasSinMedicion = 60,
}) {
  final r = <PendienteFicha>[];
  // 1.50 (B2b-08): orden por IMPACTO, no por origen técnico:
  // teléfono (el PIN viaja ahí) → acceso → medición → foto.
  if (!telefonoValido) r.add(PendienteFicha.telefonoInvalido);
  if (tieneAccesoApp == false) r.add(PendienteFicha.sinAccesoApp);
  if (ultimaMedicionEn == null) {
    r.add(PendienteFicha.sinMedicionReciente);
  } else {
    final hoyUtc =
        DateTime.utc(hoy.year, hoy.month, hoy.day);
    final medUtc = DateTime.utc(ultimaMedicionEn.year,
        ultimaMedicionEn.month, ultimaMedicionEn.day);
    // 1.36 H-C1 (136-537): la regla fijada es la de
    // la propia etiqueta («Sin medición en 60 días»):
    // el día 60 exacto YA cuenta como sin medición
    // (>=, no >).
    if (hoyUtc.difference(medUtc).inDays >= diasSinMedicion) {
      r.add(PendienteFicha.sinMedicionReciente);
    }
  }
  if (tieneFoto == false) r.add(PendienteFicha.sinFoto);
  return r;
}

/// Sección «Qué le falta» de la ficha: chips accionables.
/// Sin pendientes verificados, no ocupa espacio.
class SeccionQueFaltaFicha extends StatefulWidget {
  final int clienteId;

  /// 1.29 (FB-04): foto VERIFICADA con el criterio completo
  /// de la ficha (intención registrada, foto en el servidor
  /// o archivo local). null = aún no verificado: el
  /// pendiente «sin foto» no se afirma.
  final bool? tieneFoto;
  final bool telefonoValido;
  final DateTime? ultimaMedicionEn;

  /// Solo quien puede gestionar el acceso (dueño o permiso
  /// de generar PIN) ve el pendiente de acceso; para los
  /// demás ni se evalúa.
  final bool puedeGestionarAcceso;
  final VoidCallback onFoto;
  final VoidCallback onTelefono;
  final VoidCallback onAcceso;
  final VoidCallback onMedicion;

  const SeccionQueFaltaFicha({
    super.key,
    required this.clienteId,
    required this.tieneFoto,
    required this.telefonoValido,
    required this.ultimaMedicionEn,
    required this.puedeGestionarAcceso,
    required this.onFoto,
    required this.onTelefono,
    required this.onAcceso,
    required this.onMedicion,
  });

  @override
  State<SeccionQueFaltaFicha> createState() =>
      _SeccionQueFaltaFichaState();
}

class _SeccionQueFaltaFichaState extends State<SeccionQueFaltaFicha> {
  /// 1.39 (Argón M2-09): «verificando» es un estado LOCAL
  /// con fin garantizado: se apaga al COMPLETAR la carga
  /// (whenComplete), salga bien o mal. Antes se derivaba
  /// de `!cache.cargado`: si la carga fallaba (instalación
  /// nueva sin foto persistida + sin conexión), cargado
  /// quedaba en false y el spinner «Verificando acceso…»
  /// se quedaba fijo para siempre.
  bool _verificandoAccesoLocal = false;

  @override
  void initState() {
    super.initState();
    // Solo el dueño puede cargar el listado de accesos
    // (RPC solo-dueño): si falta, se pide y la sección se
    // repinta al aterrizar — mismo patrón que la sección
    // «Acceso App». El entrenador no puede verificar: su
    // pendiente de acceso no se afirma desde aquí.
    if (widget.puedeGestionarAcceso &&
        AuthService().isOwner &&
        !AccesoAppCache.instance.cargado) {
      _verificandoAccesoLocal = true;
      // 1.49 (A6b-31): el futuro ya no se descarta sin
      // dueño: si cargar() lanzara, su error quedaba sin
      // manejar aunque el spinner sí se apagara. Ahora el
      // fallo se traga a propósito aquí (la sección sigue
      // sin verificar, como con la caché sin cargar) y el
      // spinner se apaga en el mismo sitio de siempre.
      AccesoAppCache.instance.cargar().then((_) {},
          onError: (_) {}).whenComplete(() {
        if (mounted) {
          setState(() => _verificandoAccesoLocal = false);
        }
      });
    }
  }

  bool? get _tieneAccesoApp {
    if (!widget.puedeGestionarAcceso) return null;
    final cache = AccesoAppCache.instance;
    if (!cache.cargado) return null;
    return cache.obtener(widget.clienteId) != null;
  }

  @override
  Widget build(BuildContext context) {
    final pendientes = pendientesDeFicha(
      tieneFoto: widget.tieneFoto,
      telefonoValido: widget.telefonoValido,
      tieneAccesoApp: _tieneAccesoApp,
      ultimaMedicionEn: widget.ultimaMedicionEn,
      hoy: ahoraHabana(),
    );
    // 1.36 H-B2 (136-538): mientras el dueño espera la
    // verificación de acceso, un chip NO accionable lo dice
    // («Verificando acceso…»); la aparición de los chips se
    // anima con AnimatedSize (el Column va envuelto abajo).
    // 1.39 (Argón M2-09): manda la bandera local (con fin
    // garantizado), no el `cargado` de la caché, que un
    // fallo deja en false para siempre.
    final verificandoAcceso = widget.puedeGestionarAcceso &&
        AuthService().isOwner &&
        _verificandoAccesoLocal;
    if (pendientes.isEmpty && !verificandoAcceso) {
      // 1.50 (B2a-12): sin pendientes VERIFICADOS, la sección
      // no desaparece en silencio: deja la LÍNEA SOBRIA del
      // patrón F2H-16 («Mostrador al día») — una línea, no
      // una tarjeta: lo en cero no ocupa tarjeta. Solo se
      // afirma cuando el acceso está verificado o no aplica
      // a quien mira (sin verificar, silencio como siempre).
      final accesoVerificado =
          !widget.puedeGestionarAcceso || _tieneAccesoApp != null;
      if (!accesoVerificado) return const SizedBox.shrink();
      // 20×20 T3 · S03-155: la foto también debe estar
      // VERIFICADA — con tieneFoto aún null (sin
      // verificar), la línea afirmaba «ficha al día»
      // sobre un dato que nadie había comprobado. Sin
      // verificar, silencio, como con el acceso.
      if (widget.tieneFoto == null) return const SizedBox.shrink();
      return Padding(
        padding: const EdgeInsets.only(bottom: AppEspacio.md),
        child: Text('Sin pendientes: ficha al día',
            style: AppTexto.metadato.copyWith(
                color: AppColores.textoSecundario(context))),
      );
    }
    // E3-F (F-A · REDISENO_FICHA_TARJETAS §1.4): «Qué le
    // falta» se degrada a lo que es — una FILA DE PASTILLAS
    // al pie del bloque de información. Deja de ser tarjeta
    // protagonista con título propio que abría la pestaña:
    // las mismas pastillas accionables de siempre, sin la
    // caja ni el rótulo; en cero, no existe (shrink arriba).
    return AnimatedSize(
      duration: AppMovimiento.resuelta(context, AppMovimiento.corta),
      alignment: Alignment.topCenter,
      child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // 1.50 (B2b-08): «Verificando acceso…» es una LÍNEA DE
        // ESTADO, no un pendiente más: sale del Wrap de chips
        // accionables y va como línea propia sobre ellos.
        if (verificandoAcceso)
          Padding(
            padding: const EdgeInsets.only(bottom: AppEspacio.sm),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const SizedBox(
                  width: 14,
                  height: 14,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
                const SizedBox(width: AppEspacio.sm),
                Text('Verificando acceso…',
                    style: AppTexto.secundario.copyWith(
                        color: AppColores.textoSecundario(context))),
              ],
            ),
          ),
        Wrap(
          spacing: AppEspacio.sm,
          runSpacing: AppEspacio.sm,
          children: [
            // 1.48 (F2A-07): cada pendiente lleva el color
            // de su clase — no todos comparten el mismo chip
            // neutro (021-16).
            for (final p in pendientes)
              ActionChip(
                avatar: Icon(_icono(p),
                    size: 18, color: _colorPendiente(p, context)),
                label: Text(_etiqueta(p)),
                onPressed: _accion(p),
              ),
          ],
        ),
        const SizedBox(height: AppEspacio.md),
      ],
      ),
    );
  }

  /// 1.48 (F2A-07): color por clase de pendiente.
  Color _colorPendiente(PendienteFicha p, BuildContext context) =>
      switch (p) {
        PendienteFicha.sinFoto => AppColores.info,
        PendienteFicha.telefonoInvalido => AppColores.alerta,
        PendienteFicha.sinAccesoApp => AppColores.naranja,
        PendienteFicha.sinMedicionReciente =>
          AppColores.textoSecundario(context),
      };

  IconData _icono(PendienteFicha p) => switch (p) {
        PendienteFicha.sinFoto => Icons.photo_camera_rounded,
        PendienteFicha.telefonoInvalido => Icons.phone_rounded,
        PendienteFicha.sinAccesoApp => Icons.key_rounded,
        PendienteFicha.sinMedicionReciente =>
          Icons.monitor_weight_rounded,
      };

  String _etiqueta(PendienteFicha p) => switch (p) {
        PendienteFicha.sinFoto => 'Sin foto',
        PendienteFicha.telefonoInvalido => 'Teléfono no válido',
        PendienteFicha.sinAccesoApp => 'Sin acceso a la app',
        PendienteFicha.sinMedicionReciente =>
          widget.ultimaMedicionEn == null
              ? 'Sin mediciones'
              : 'Sin medición en 60 días',
      };

  VoidCallback _accion(PendienteFicha p) => switch (p) {
        PendienteFicha.sinFoto => widget.onFoto,
        PendienteFicha.telefonoInvalido => widget.onTelefono,
        PendienteFicha.sinAccesoApp => widget.onAcceso,
        PendienteFicha.sinMedicionReciente => widget.onMedicion,
      };
}
