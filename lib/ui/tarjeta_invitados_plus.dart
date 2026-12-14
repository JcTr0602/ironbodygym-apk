/// 1.42 (INV-INICIO-G142): la tarjeta «Invitados · App Plus»
/// de Inicio (Mostrador del dueño, 3.ª posición: Dinero →
/// Acción → esta tarjeta → Puertas).
///
/// Piezas que implementa (fuentes verificadas en el Paso 0):
/// - F1/F20/F22 + §3 de la auditoría de Invitados/Plus:
///   cifras vivas de `invitados_resumen` y de la bandeja de
///   reportes; cada cifra tocable abre la lista en su filtro
///   (`filtroInicial`, que ya existía sin llamadores) y los
///   reportes abren la bandeja. El desglose de reportes de
///   `SenalAtencion` (F20, código muerto) por fin se pinta:
///   aquí, con su dinero (D2).
/// - C1/C2: degradación POR FUENTE — la parte que falla se
///   dice «sin verificar» con su reintento y jamás se afirma
///   un cero; sin conexión, el bloque resumen enseña la
///   última foto guardada SOLO si existe (la caché de
///   invitados no guarda cifra de reportes: ese bloque no
///   tiene foto y se dice «sin verificar»).
/// - Reglas de cero de §3 + ND7: ninguna cifra en cero se
///   pinta; con todo en cero VERIFICADO la tarjeta colapsa
///   a una línea tocable «Invitados · App Plus — Todo en
///   orden ✓» que lleva a la lista, sin rejilla de ceros.
/// - D1: orden por urgencia (reportes → lo que vence → el
///   volumen al final). D2: la cifra de reportes lleva el
///   dinero: «3 000 CUP por confirmar · 3 reportes»
///   (importe primero desde B9b-14).
/// - D11·HD9: las seis celdas son tocables, se nota (icono
///   + chevron en la cabecera, superficie propia por celda)
///   y miden ≥ 48 de alto. HD10: la cifra va con FittedBox
///   a una línea — 4 dígitos no rompen en pantallas
///   estrechas. D12: el dorado Plus sale de
///   [AppColores.doradoPlusDe] (par oscuro declarado).
/// - F21 + HD1·F10·D11: la línea plegada secundaria — solo
///   si hay — con caducados, convertidos y reportes
///   vencidos recientes (7 días); cada segmento abre SU
///   filtro (los vencidos abren la bandeja, donde viven).
///
/// La foto la compone Home en su segundo pase del dueño
/// (la MISMA llamada a `pendientes()` alimenta la señal de
/// atención de la barra: una sola fuente por pase, C2) y
/// el regreso de la lista o la bandeja la refresca porque
/// la navegación de Home (`_ir`) recarga al volver (C3).
library;

import 'package:flutter/material.dart';

import '../invitados.dart';
import '../negocio.dart';
import '../plus_reportes.dart';
import 'componentes.dart';
import 'diseno.dart';

/// Foto de la tarjeta: el resultado del segundo pase del
/// dueño, fuente a fuente. Un bloque en null (o con su
/// marca [sinVerificar]) NO es un cero: es «sin verificar».
class FotoInvitadosInicio {
  /// Conteos de `invitados_resumen`; null = nunca leídos.
  final InvitadosConteos? resumen;

  /// El resumen vino de la caché offline (última foto
  /// guardada): se pinta marcado como foto (C1).
  final bool resumenDeFoto;

  /// La lectura del resumen falló en el último pase (la
  /// cifra pintada, si la hay, es la última buena o la
  /// foto — nunca un cero afirmado).
  final bool resumenSinVerificar;

  /// Reportes pendientes (la misma lista que alimenta la
  /// señal de atención de Home); null = nunca leídos.
  final List<ReportePlus>? pendientes;
  final bool pendientesSinVerificar;

  /// Reportes vencidos (ventana de 24 h cerrada); null =
  /// nunca leídos. La línea plegada solo pinta los
  /// recientes (7 días, [vencidosRecientesPlus]).
  final List<ReportePlus>? vencidos;
  final bool vencidosSinVerificar;

  // Sin const desde A9c-05: la foto memoriza su última
  // derivación de vencidos recientes (campos de caché
  // mutables abajo); ningún llamador la construía const.
  FotoInvitadosInicio({
    this.resumen,
    this.resumenDeFoto = false,
    this.resumenSinVerificar = false,
    this.pendientes,
    this.pendientesSinVerificar = false,
    this.vencidos,
    this.vencidosSinVerificar = false,
  });

  int get reportes => pendientes?.length ?? 0;

  /// 1.43 (YUNQUE 1.42 · B-06): el conteo es el EXACTO de la
  /// lista. La regla F2 del «100+» era de la época de una
  /// sola página; desde INV-BANDEJA, pendientes() pagina
  /// hasta agotar y esta lista ES el universo completo —
  /// el «100+» convivía con un monto que sumaba los 150
  /// reales y con la señal de Home, que contaba exacto.
  String get reportesTxt => fmtMonto(reportes);

  /// D2: el dinero en juego de los reportes pendientes.
  double get montoReportes =>
      (pendientes ?? const []).fold(0.0, (s, r) => s + r.monto);

  /// F21: vencidos de los últimos 7 días (los de la línea
  /// plegada); sin lectura no hay línea (no se inventa).
  // 1.49 (A9c-05): memorizado por (lista, instante): la
  // tarjeta pide los vencidos recientes varias veces en
  // el mismo build con el mismo ahora (todoEnCeroVerificado
  // y los segmentos plegados).
  List<ReportePlus>? _vencRecCache;
  List<ReportePlus>? _vencRecCacheDe;
  DateTime? _vencRecCacheAhora;

  List<ReportePlus> vencidosRecientes(DateTime ahora) {
    final v = vencidos;
    if (v == null) return const [];
    final cache = _vencRecCache;
    if (cache != null &&
        identical(_vencRecCacheDe, v) &&
        _vencRecCacheAhora == ahora) {
      return cache;
    }
    final res = vencidosRecientesPlus(v, ahora);
    _vencRecCache = res;
    _vencRecCacheDe = v;
    _vencRecCacheAhora = ahora;
    return res;
  }

  /// ND7: todo en cero VERIFICADO — resumen leído, reportes
  /// leídos, vencidos leídos y ninguna cifra (ni la línea
  /// plegada) con algo.
  bool todoEnCeroVerificado(DateTime ahora) {
    final r = resumen;
    if (r == null || pendientes == null || vencidos == null) return false;
    if (resumenSinVerificar || pendientesSinVerificar || vencidosSinVerificar) {
      return false;
    }
    return r.total == 0 &&
        r.nuevos == 0 &&
        r.plus == 0 &&
        r.plusPorVencer == 0 &&
        r.porExpirar == 0 &&
        // F2D-20 (077-01): caducados y convertidos también
        // cuentan — son cifras que la propia tarjeta pinta
        // en la línea plegada; con alguna > 0 NO es «todo
        // en orden». null = el servidor aún no los envía
        // (tampoco se pintan: no afirman ni niegan).
        (r.caducados ?? 0) == 0 &&
        (r.convertidos ?? 0) == 0 &&
        reportes == 0 &&
        vencidosRecientes(ahora).isEmpty;
  }
}

/// YUNQUE 1.42 (B-01): resolución del bloque resumen de la
/// foto tras UN pase de lectura de Home. `resumen()` nunca
/// lanza: en fallo devuelve null (el error queda en su
/// canal lateral). Si el pase no trajo lectura, el resumen
/// previo se conserva pero marcado SIN VERIFICAR — antes,
/// con foto previa, el pase fallido dejaba la marca en
/// falso y la tarjeta podía colapsar a «Todo en orden ✓»
/// (ND7) sobre un resumen no verificado en ese pase: la
/// violación que el fix DEF-P3H1-01 cerraba por el getter
/// volvía por la alimentación. Sin previo, la caché
/// sostiene el bloque como foto, también sin verificar.
/// Función pura.
({InvitadosConteos? resumen, bool deFoto, bool sinVerificar})
resolverResumenPaseInvitados({
  required InvitadosConteos? leido,
  required InvitadosConteos? previo,
  required bool previoDeFoto,
  required InvitadosConteos? cache,
}) {
  if (leido != null) {
    return (resumen: leido, deFoto: false, sinVerificar: false);
  }
  if (previo != null) {
    return (resumen: previo, deFoto: previoDeFoto, sinVerificar: true);
  }
  if (cache != null) {
    return (resumen: cache, deFoto: true, sinVerificar: true);
  }
  return (resumen: null, deFoto: false, sinVerificar: true);
}

/// Una celda tocable de la rejilla (D1/D11): su filtro de
/// la lista. (Nota F2D-21/077-14: ninguna celda emite hoy
/// filtro null; si llegara, `_celda` abre la lista en
/// «todos» — la bandeja es destino de la fila de reportes
/// y de los segmentos plegados, no de las celdas.)
class CeldaInvitadosInicio {
  final String id;
  final String valorTxt;
  final String etiqueta;
  final String? filtro;

  /// F2D-21 (077-08): urgencia ≠ volumen — las celdas que
  /// vencen se distinguen visualmente de los contadores.
  final bool urgente;
  const CeldaInvitadosInicio({
    required this.id,
    required this.valorTxt,
    required this.etiqueta,
    required this.filtro,
    this.urgente = false,
  });
}

/// D1 (PURO): las celdas de la rejilla en orden de
/// URGENCIA — primero lo que vence (Plus por vencer,
/// cuentas por expirar) y el volumen al final (invitados,
/// nuevos, Plus activos). Los reportes NO van en la
/// rejilla: son la fila ancha protagonista sobre ella
/// (D2). Las cifras en cero no producen celda (§3).
List<CeldaInvitadosInicio> celdasInvitadosInicio(FotoInvitadosInicio foto) {
  final r = foto.resumen;
  if (r == null) return const [];
  // F2D-21 (077-11/077-12): las etiquetas nombran el
  // subconjunto («cuentas de invitados…») y los contadores
  // llevan el formato de miles de la casa (fmtMonto), como
  // el dinero de la misma tarjeta — fuera el «1000» crudo.
  return [
    if (r.plusPorVencer > 0)
      CeldaInvitadosInicio(
        id: 'plus_por_vencer',
        valorTxt: fmtMonto(r.plusPorVencer),
        etiqueta: 'Plus por vencer',
        filtro: 'plus_por_vencer',
        urgente: true,
      ),
    if (r.porExpirar > 0)
      CeldaInvitadosInicio(
        id: 'por_expirar',
        valorTxt: fmtMonto(r.porExpirar),
        etiqueta: 'Cuentas de invitados por expirar',
        filtro: 'por_expirar',
        urgente: true,
      ),
    if (r.total > 0)
      CeldaInvitadosInicio(
        id: 'todos',
        valorTxt: fmtMonto(r.total),
        etiqueta: 'Invitados',
        filtro: 'todos',
      ),
    if (r.nuevos > 0)
      CeldaInvitadosInicio(
        id: 'nuevos',
        valorTxt: fmtMonto(r.nuevos),
        etiqueta: 'Nuevos (7 días)',
        filtro: 'nuevos',
      ),
    if (r.plus > 0)
      CeldaInvitadosInicio(
        id: 'plus',
        valorTxt: fmtMonto(r.plus),
        etiqueta: 'Plus activos',
        filtro: 'plus',
      ),
  ];
}

/// Un segmento de la línea plegada (F21/HD1/D11): su
/// destino es su propio filtro; los reportes vencidos
/// llevan `filtro == null` porque su casa es la bandeja.
class SegmentoPlegadoInvitados {
  final String texto;
  final String? filtro;
  const SegmentoPlegadoInvitados({required this.texto, this.filtro});
}

/// F21 + HD1·F10 (PURO): los segmentos de la línea
/// secundaria — caducados y convertidos SOLO si el
/// servidor los envió (llegan null si su oleada no está:
/// no se inventan desde la página) y reportes vencidos
/// recientes SOLO si hay. Sin segmentos, no hay línea.
List<SegmentoPlegadoInvitados> segmentosPlegadosInvitados(
  FotoInvitadosInicio foto,
  DateTime ahora,
) {
  final r = foto.resumen;
  final venc = foto.vencidosRecientes(ahora);
  return [
    if ((r?.caducados ?? 0) > 0)
      SegmentoPlegadoInvitados(
        texto: r!.caducados == 1
            ? '1 caducado'
            : '${fmtMonto(r.caducados)} caducados',
        filtro: 'caducados',
      ),
    if ((r?.convertidos ?? 0) > 0)
      SegmentoPlegadoInvitados(
        texto: r!.convertidos == 1
            ? '1 ya es cliente'
            : '${fmtMonto(r.convertidos)} ya son clientes',
        filtro: 'convertidos',
      ),
    if (venc.isNotEmpty)
      SegmentoPlegadoInvitados(
        texto: venc.length == 1
            ? '1 reporte vencido'
            : '${fmtMonto(venc.length)} reportes vencidos',
      ),
  ];
}

/// D2 (PURO): la frase del dinero de los reportes —
/// «3 000 CUP por confirmar · 3 reportes», con el conteo
/// EXACTO de la lista paginada (B-06: fuera el «100+» de
/// la época de una página, incoherente con el monto).
/// 1.50 (B9b-14): el IMPORTE va PRIMERO — es el dato
/// protagonista (dinero por confirmar) y la fila se pinta
/// a 2 líneas con elipsis: con el importe al final, la
/// elipsis se comía justo el dinero.
String textoReportesPorConfirmar(FotoInvitadosInicio foto) {
  final n = foto.reportesTxt;
  final sustantivo = foto.reportes == 1 ? 'reporte' : 'reportes';
  return '${fmtMonto(foto.montoReportes)} CUP por confirmar · '
      '$n $sustantivo';
}

/// Pieza-2 (Gestión 1.48, pieza original 2 de LISTA.md):
/// ¿debe pintarse la tarjeta en estado «cargando»? Mientras
/// el primer pase de datos del dueño no completa NO hay
/// foto: antes Home dejaba el hueco vacío y la tarjeta
/// parecía haber «desaparecido» tras actualizar (campo de
/// Jc, 2026-12-07). La regla: solo el dueño tiene tarjeta,
/// y sin foto se pinta [TarjetaInvitadosPlusCargando] —
/// nunca un cero inventado ni un hueco. Con foto (aunque
/// sostenga la última guardada) manda la tarjeta normal.
bool tarjetaInvitadosEnCargando({
  required bool esDueno,
  required bool tieneFoto,
}) => esDueno && !tieneFoto;

/// Pieza-2: la tarjeta «Invitados · App Plus» en estado
/// CARGANDO — misma cabecera e identidad que la tarjeta
/// con datos, con la señal de carga del contrato honesto
/// (P-GES-08) en el cuerpo. No afirma ninguna cifra: el
/// primer pase del dueño aún no ha completado.
class TarjetaInvitadosPlusCargando extends StatelessWidget {
  const TarjetaInvitadosPlusCargando({super.key});

  @override
  Widget build(BuildContext context) {
    return Tarjeta(
      key: const ValueKey('invitados-inicio-cargando'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                Icons.workspace_premium_rounded,
                size: 22,
                color: AppColores.doradoPlusDe(context),
              ),
              const SizedBox(width: AppEspacio.sm),
              const Expanded(
                child: Text('Invitados · App Plus', style: AppTexto.titulo),
              ),
            ],
          ),
          const SizedBox(height: AppEspacio.md),
          const EstadoCargando(texto: 'Cargando invitados y Plus…'),
        ],
      ),
    );
  }
}

/// La tarjeta en sí. Stateless: Home le pasa la foto y los
/// tres destinos (lista con filtro, bandeja, reintento).
class TarjetaInvitadosPlus extends StatelessWidget {
  final FotoInvitadosInicio foto;

  /// «Ahora» para el recorte de vencidos recientes (Home
  /// pasa `ahoraHabana()`; los tests, su instante fijo).
  final DateTime ahora;
  final void Function(String filtro) onAbrirLista;
  final VoidCallback onAbrirReportes;
  final VoidCallback onReintentar;

  const TarjetaInvitadosPlus({
    super.key,
    required this.foto,
    required this.ahora,
    required this.onAbrirLista,
    required this.onAbrirReportes,
    required this.onReintentar,
  });

  @override
  Widget build(BuildContext context) {
    // ND7: cero total verificado → una sola línea tocable.
    if (foto.todoEnCeroVerificado(ahora)) {
      return Tarjeta(
        key: const ValueKey('invitados-inicio-colapsada'),
        padding: EdgeInsets.zero,
        child: InkWell(
          borderRadius: BorderRadius.circular(AppRadio.lg),
          onTap: () => onAbrirLista('todos'),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 48),
            child: Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: AppEspacio.lg,
                vertical: AppEspacio.sm,
              ),
              child: Row(
                children: [
                  Icon(
                    Icons.workspace_premium_rounded,
                    size: 20,
                    color: AppColores.doradoPlusDe(context),
                  ),
                  const SizedBox(width: AppEspacio.sm),
                  const Expanded(
                    child: Text(
                      'Invitados · App Plus — Todo en orden ✓',
                      style: AppTexto.subtitulo,
                    ),
                  ),
                  const Icon(Icons.chevron_right_rounded, size: 20),
                ],
              ),
            ),
          ),
        ),
      );
    }

    final celdas = celdasInvitadosInicio(foto);
    final segmentos = segmentosPlegadosInvitados(foto, ahora);
    final hayReportes = foto.pendientes != null && foto.reportes > 0;
    return Tarjeta(
      key: const ValueKey('invitados-inicio-tarjeta'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Cabecera = el cuerpo de la tarjeta (§3): toque →
          // la lista en «todos». Chevron + superficie: se
          // nota que es puerta (D11).
          InkWell(
            key: const ValueKey('invitados-inicio-cabecera'),
            borderRadius: BorderRadius.circular(AppRadio.md),
            onTap: () => onAbrirLista('todos'),
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 48),
              child: Row(
                children: [
                  Icon(
                    Icons.workspace_premium_rounded,
                    size: 22,
                    color: AppColores.doradoPlusDe(context),
                  ),
                  const SizedBox(width: AppEspacio.sm),
                  const Expanded(
                    // F2D-21 (077-04): la cabecera genérica baja
                    // de peso — los reportes (dinero) mandan.
                    child: Text('Invitados · App Plus',
                        style: AppTexto.subtitulo),
                  ),
                  const Icon(Icons.chevron_right_rounded, size: 22),
                ],
              ),
            ),
          ),
          // D1 + D2: los reportes abren la tarjeta — fila
          // ancha tocable con su dinero, a la bandeja.
          if (hayReportes) ...[
            const SizedBox(height: AppEspacio.sm),
            Material(
              key: const ValueKey('invitados-inicio-reportes'),
              color: AppColores.doradoPlusDe(context).withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(AppRadio.md),
              child: InkWell(
                borderRadius: BorderRadius.circular(AppRadio.md),
                onTap: onAbrirReportes,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: 48),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: AppEspacio.md,
                      vertical: AppEspacio.sm,
                    ),
                    child: Row(
                      children: [
                        Icon(
                          Icons.fact_check_rounded,
                          size: 20,
                          color: AppColores.doradoPlusDe(context),
                        ),
                        const SizedBox(width: AppEspacio.sm),
                        Expanded(
                          child: Text(
                            textoReportesPorConfirmar(foto),
                            // F2D-21 (077-10): recorte también
                            // para el texto largo del dinero.
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: AppTexto.conTabulares(
                              AppTexto.cuerpo.copyWith(
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                        ),
                        const Icon(Icons.chevron_right_rounded, size: 20),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ],
          // La rejilla de celdas (2 columnas, como la del
          // Buzón; la impar se expande: cero huecos).
          if (celdas.isNotEmpty) ...[
            const SizedBox(height: AppEspacio.sm),
            for (var f = 0; f < celdas.length; f += 2) ...[
              if (f > 0) const SizedBox(height: AppEspacio.sm),
              IntrinsicHeight(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Expanded(child: _celda(context, celdas[f])),
                    if (f + 1 < celdas.length) ...[
                      const SizedBox(width: AppEspacio.sm),
                      Expanded(child: _celda(context, celdas[f + 1])),
                    ],
                  ],
                ),
              ),
            ],
          ],
          // F21/HD1: la línea plegada, solo si hay segmentos;
          // cada segmento abre su filtro (D11).
          if (segmentos.isNotEmpty) ...[
            const SizedBox(height: AppEspacio.sm),
            Wrap(
              key: const ValueKey('invitados-inicio-plegada'),
              spacing: AppEspacio.sm,
              runSpacing: AppEspacio.xs,
              children: [
                for (final s in segmentos)
                  InkWell(
                    key: ValueKey('invitados-inicio-seg-${s.texto}'),
                    borderRadius: BorderRadius.circular(AppRadio.sm),
                    onTap: () => s.filtro != null
                        ? onAbrirLista(s.filtro!)
                        : onAbrirReportes(),
                    child: ConstrainedBox(
                      // F2D-21 (077-07/077-13): los segmentos
                      // son ACCIONES — diana de 48 dp y estilo
                      // de acción, no de nota al pie.
                      constraints: const BoxConstraints(minHeight: 48),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: AppEspacio.xs,
                          vertical: AppEspacio.sm,
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              s.texto,
                              style: AppTexto.subtitulo.copyWith(
                                color: AppColores.doradoPlusDe(context),
                              ),
                            ),
                            Icon(
                              Icons.chevron_right_rounded,
                              size: 16,
                              color: AppColores.doradoPlusDe(context),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ],
          // C1: la foto guardada se dice como foto.
          if (foto.resumenDeFoto) ...[
            const SizedBox(height: AppEspacio.sm),
            Text(
              'Sin conexión: cifras de la última foto guardada.',
              style: AppTexto.metadato.copyWith(
                color: AppColores.textoSecundario(context),
              ),
            ),
          ],
          // F2D-20 (077-02): el fallo de sincronización se
          // dice UNA vez — antes cada fuente fallida pintaba
          // su propia línea con su propio «Reintentar» y el
          // mismo fallo podía decirse hasta cuatro veces en
          // la tarjeta. Una sola línea nombra las fuentes
          // afectadas (o «aún sin datos» si ninguna se leyó
          // nunca, 077-06) y ofrece UN reintento.
          if (_fuentesSinVerificar.isNotEmpty)
            _lineaSinVerificar(_textoSinVerificar),
        ],
      ),
    );
  }

  /// F2D-20 (077-02/077-06): las fuentes que no se pudieron
  /// verificar en el último pase (o que nunca se leyeron).
  List<String> get _fuentesSinVerificar => [
    if (foto.resumenSinVerificar || foto.resumen == null) 'invitados',
    if (foto.pendientesSinVerificar || foto.pendientes == null)
      'reportes por confirmar',
    if (foto.vencidosSinVerificar || foto.vencidos == null) 'reportes vencidos',
  ];

  String get _textoSinVerificar {
    if (foto.resumen == null &&
        foto.pendientes == null &&
        foto.vencidos == null) {
      return 'Invitados y Plus: aún sin datos';
    }
    return 'Sin verificar: ${_fuentesSinVerificar.join(' · ')}';
  }

  /// F2D-20 (077-05): las cifras sostenidas por foto o sin
  /// verificar NO se pintan con la autoridad de las
  /// verificadas: van atenuadas en su propia celda.
  bool get _cifrasAtenuadas => foto.resumenSinVerificar || foto.resumenDeFoto;

  Widget _celda(BuildContext context, CeldaInvitadosInicio celda) {
    return Material(
      key: ValueKey('invitados-inicio-celda-${celda.id}'),
      // F2D-21 (077-08): la urgencia se distingue del
      // volumen — tinte de alerta en las celdas que vencen.
      color: celda.urgente
          ? AppColores.alerta.withValues(alpha: 0.12)
          : AppColores.superficieElevada(context),
      borderRadius: BorderRadius.circular(AppRadio.md),
      child: InkWell(
        borderRadius: BorderRadius.circular(AppRadio.md),
        onTap: () => onAbrirLista(celda.filtro ?? 'todos'),
        child: ConstrainedBox(
          // D11·HD9: diana ≥ 48 de alto, siempre.
          constraints: const BoxConstraints(minHeight: 56),
          child: Padding(
            padding: const EdgeInsets.all(AppEspacio.sm),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                // HD10: la cifra no se parte ni desborda en
                // pantallas estrechas — una línea que escala.
                FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: Text(
                    celda.valorTxt,
                    maxLines: 1,
                    // F2D-20 (077-05): cifra de foto o sin
                    // verificar → atenuada en la celda.
                    // 1.50 (B9b-16): la URGENCIA también se
                    // dice en la cifra (rol de texto de
                    // alerta), no solo en el fondo al 0,12 —
                    // una celda que vence no se distinguía
                    // de un vistazo.
                    style: AppTexto.conTabulares(
                      AppTexto.displayPequeno.copyWith(
                        fontWeight: FontWeight.w700,
                        color: _cifrasAtenuadas
                            ? AppColores.textoSecundario(context)
                            : celda.urgente
                                ? AppColores.alertaTexto(context)
                                : null,
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  // 1.50 (B9b-15): la etiqueta va LIMPIA —
                  // el «sin verificar» se dice UNA vez en la
                  // franja única con su Reintentar
                  // (_lineaSinVerificar, F2D-20); el sufijo
                  // por celda lo repetía en cada cifra. La
                  // atenuación de la cifra se queda.
                  celda.etiqueta,
                  style: AppTexto.secundario,
                  maxLines: 2,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _lineaSinVerificar(String texto) {
    return Padding(
      padding: const EdgeInsets.only(top: AppEspacio.sm),
      child: Row(
        children: [
          const Icon(
            Icons.cloud_off_rounded,
            size: 16,
            color: AppColores.alerta,
          ),
          const SizedBox(width: AppEspacio.xs),
          Expanded(child: Text(texto, style: AppTexto.secundario)),
          TextButton(
            onPressed: onReintentar,
            style: TextButton.styleFrom(
              // F2D-21 (077-03): diana de 48 dp — fuera el
              // botón enano con padding cero y shrinkWrap.
              padding: const EdgeInsets.symmetric(
                horizontal: AppEspacio.md,
              ),
              minimumSize: const Size(48, 48),
              tapTargetSize: MaterialTapTargetSize.padded,
            ),
            child: const Text('Reintentar'),
          ),
        ],
      ),
    );
  }
}
