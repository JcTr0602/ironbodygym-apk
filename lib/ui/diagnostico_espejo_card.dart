import 'dart:async';

import 'package:flutter/material.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import '../app_log.dart';
import '../auth.dart';
import '../version_app.dart';
import '../diagnostico_espejo.dart';
import '../errores_sync.dart';
import '../localdb.dart';
import '../sis_admin.dart';
import '../sync.dart';
import '../tiempo.dart';
import 'componentes.dart';
import 'diseno.dart';

/// 1.23 (W1): tarjeta de diagnóstico ante un espejo de
/// clientes vacío. Se coloca en Home y en Buscar; se evalúa
/// sola al montarse y NO pinta nada cuando el espejo está
/// sano (el caso normal: un conteo + dos lecturas de meta).
///
/// Acciones:
/// - Sincronizar ahora: reintenta la bajada en el momento.
/// - Exportar bitácora: SOLO el dueño, como en Ajustes (la
///   bitácora es material de diagnóstico sensible); exporta
///   la completa del momento, que es la evidencia del fallo.
/// - Reportar por WhatsApp: cualquier usuario; manda al dueño
///   el resumen del diagnóstico (versión, testigo, última
///   sync buena, pendientes), el mismo canal del «Reportar
///   problema» de Ajustes.
/// - Es correcto: el vacío es legítimo (se borraron todos los
///   clientes a propósito); pone el testigo a 0 con
///   confirmación y la tarjeta no vuelve.
class TarjetaDiagnosticoEspejo extends StatefulWidget {
  const TarjetaDiagnosticoEspejo({super.key, this.cicloSyncParaTest});

  /// Costura de test (G08-3): sustituye el ciclo de sync
  /// que dispara «Sincronizar ahora». En producción es
  /// null y corre el ciclo completo del motor.
  final Future<void> Function()? cicloSyncParaTest;

  @override
  State<TarjetaDiagnosticoEspejo> createState() =>
      _TarjetaDiagnosticoEspejoState();
}

class _TarjetaDiagnosticoEspejoState
    extends State<TarjetaDiagnosticoEspejo> {
  DiagnosticoEspejo? _diag;
  bool _cargado = false;
  bool _sincronizando = false;
  // P-GES-84: el resultado del último rescate, comparado con
  // lo que había, queda PINTADO en la tarjeta (no solo snack).
  String? _palabraRescate;
  // (1.36 H-B4 136-909) el fallo de la evaluación se dice.
  bool _falloEvaluar = false;

  @override
  void initState() {
    super.initState();
    _evaluar();
  }

  // 1.50 (A1-22·d): generación y bandera de evaluación —
  // las evaluaciones solapadas (Reintentar durante la
  // lectura) ya no gana la última en terminar, y el botón
  // Reintentar se apaga mientras una corre.
  int _genEvaluar = 0;
  bool _evaluando = false;

  Future<void> _evaluar() async {
    final gen = ++_genEvaluar;
    _evaluando = true;
    // Yunque B (cierre de la oleada): la evaluación es un
    // diagnóstico en segundo plano lanzado sin esperar desde
    // initState — si la BD se cierra o se reinicia en mitad
    // de la lectura (cierre de la app, recarga), el error NO
    // puede quedar como excepción sin atrapar: la tarjeta
    // simplemente no sale. La suite lo cazó al alargarse la
    // carga de Home (YB-FLU-01): la evaluación aterrizaba
    // tras el reinicio de la BD del siguiente test.
    try {
      final d = await evaluarEspejoVacio();
      if (!mounted || gen != _genEvaluar) return;
      setState(() {
        _diag = d;
        _cargado = true;
        _falloEvaluar = false;
      });
    } catch (e) {
      // (1.36 H-B4 136-909) antes el fallo era invisible:
      // la tarjeta simplemente no salía.
      AppLog.error('sync', 'diag_espejo_evaluar_fallo', d: '$e');
      if (!mounted || gen != _genEvaluar) return;
      setState(() {
        _cargado = true;
        _falloEvaluar = true;
      });
    } finally {
      if (gen == _genEvaluar) _evaluando = false;
    }
  }

  Future<void> _sincronizar() async {
    setState(() => _sincronizando = true);
    // 1.36 (136-908): el desenlace del ciclo se CAPTURA: la
    // tarjeta jamás afirma que la sincronización terminó
    // bien cuando el ciclo falló, ni siquiera si el espejo
    // acabó con filas (pudieron bajar en una bajada parcial).
    var cicloOk = false;
    try {
      // G08-3: el problema de esta tarjeta es un espejo
      // vacío que necesita BAJADA — el botón corría solo el
      // push y jamás traía un cliente. Ahora corre el ciclo
      // COMPLETO del motor (subida y bajada).
      final ciclo = widget.cicloSyncParaTest;
      if (ciclo != null) {
        await ciclo();
        cicloOk = true;
      } else {
        final res = await SyncEngine.instance.run(forzar: true);
        cicloOk = res.corrio && res.error == null;
      }
    } catch (_) {
      // El motor ya registra y clasifica sus fallos; aquí el
      // ciclo queda marcado como NO ok y se re-evalúa el
      // espejo tras el intento.
      cicloOk = false;
    }
    if (!mounted) return;
    setState(() => _sincronizando = false);
    // 1.50 (A1-21·d): el testigo de clientes que HABÍA se
    // captura ANTES de re-evaluar — _evaluar() puede dejar
    // _diag en null y el veredicto de rescate se calculaba
    // con previos=0 en vez del testigo original que
    // P-GES-84 manda usar.
    final previosAntes = _diag?.clientesPrevios ?? 0;
    await _evaluar();
    if (!mounted) return;
    // G08-3: el aviso de recuperación solo se dice tras
    // COMPROBAR que el espejo ya tiene filas. Antes se
    // afirmaba «Datos recuperados» por el solo hecho de
    // que el diagnóstico se apagara, sin mirar el espejo.
    // 1.36 (136-908): la comprobación cuenta las filas
    // LEGIBLES del espejo (conteoMirrorLegible, el mismo
    // conteo de la evaluación del W1), no el conteo crudo:
    // con el JSON dañado, el conteo crudo veía filas que
    // ninguna pantalla puede leer y la tarjeta celebraba
    // una recuperación fantasma.
    var filas = 0;
    var conteoOk = true;
    // 1.49 (A1-06·d): la evaluación que acaba de correr YA
    // contó los clientes legibles; solo se vuelve a contar si
    // no hay conteo de esa evaluación (p. ej. si falló).
    final conteoEvaluado = ultimoConteoEspejoEvaluado;
    if (conteoEvaluado != null) {
      filas = conteoEvaluado;
    } else {
      try {
        filas =
            (await LocalDb.instance.conteoMirrorLegible('clientes'))
                .legibles;
      } catch (_) {
        conteoOk = false;
      }
    }
    if (!mounted) return;
    // P-GES-84: el rescate se juzga contra los clientes que
    // HABÍA (clientesPrevios): completo/parcial/vacío y, si
    // el conteo falló, indeterminado — y queda en la tarjeta.
    // (El testigo es previosAntes, capturado antes de
    // re-evaluar — A1-21·d.)
    final previos = previosAntes;
    final resultado = resultadoRescateEspejo(
      clientesPrevios: previos,
      clientesTrasRescate: conteoOk ? filas : null,
    );
    setState(() {
      _palabraRescate = palabraRescate(resultado, previos: previos);
    });
    // 1.53 (enjambre de sync, D10-10 CONFIRMADO): un rescate
    // PARCIAL no se anuncia como éxito total — antes el snack
    // salía verde con «Datos recuperados» aunque hubieran
    // vuelto 5 de 200 clientes. La palabra parcial manda
    // sobre el verde, haya terminado bien el ciclo o no.
    if (resultado == ResultadoRescate.parcial) {
      mostrarSnack(
          context,
          'Rescate parcial: volvieron $filas de los $previos '
          'clientes que había.',
          significado: SignificadoChip.alerta);
    } else if (filas > 0 && cicloOk) {
      mostrarSnack(context, 'Datos recuperados. Ya se ven los clientes.',
          significado: SignificadoChip.exito);
    } else if (filas > 0) {
      mostrarSnack(
          context,
          'Ya se ven clientes, pero la sincronización no '
          'terminó bien. Vuelve a sincronizar para '
          'completarla.',
          significado: SignificadoChip.alerta);
    } else if (cicloOk) {
      mostrarSnack(
          context,
          'La sincronización terminó, pero la lista de '
          'clientes sigue vacía.',
          significado: SignificadoChip.alerta);
    } else {
      mostrarSnack(
          context,
          'La sincronización no se pudo completar y la '
          'lista de clientes sigue vacía.',
          significado: SignificadoChip.error);
    }
  }

  Future<void> _exportarBitacora() async {
    // F2E-16: la bitácora completa es material sensible
    // (solo dueño) y sale del teléfono: pide la misma
    // confirmación que ya pide el reporte por WhatsApp.
    final confirma = await DialogoApp.confirmar(
      context,
      titulo: 'Exportar bitácora',
      mensaje: 'Se compartirá la bitácora COMPLETA de la '
          'app fuera de este teléfono. Solo compártela con '
          'quien deba revisarla.',
      aceptar: 'Exportar',
      icono: IconosCasa.descripcion,
    );
    if (confirma != true || !mounted) return;
    try {
      final (path, _) =
          await AppLog.exportar(versionApp: VersionApp.sello());
      await Share.shareXFiles([XFile(path)],
          text: 'Bitácora Iron Body Gym (espejo vacío)');
    } catch (e) {
      if (!mounted) return;
      mostrarSnack(context, 'No se pudo exportar la bitácora: ${mensajeErrorAmable(e)}',
          significado: SignificadoChip.error);
    }
  }

  Future<void> _reportarWhatsApp() async {
    final d = _diag;
    if (d == null) return;
    // (1.36 H-B4 136-909) confirmación visible: el reporte
    // sale del teléfono con datos del diagnóstico.
    final confirma = await DialogoApp.confirmar(
      context,
      titulo: 'Reportar al dueño',
      mensaje: 'Se abrirá WhatsApp con el resumen del '
          'diagnóstico (versión, clientes que había, última '
          'sincronización buena y pendientes por subir).',
      aceptar: 'Abrir WhatsApp',
      icono: Icons.chat_outlined,
    );
    if (confirma != true || !mounted) return;
    // 1.50 (A1-25·d): leer la versión y abrir WhatsApp van
    // protegidos — un fallo ahí era silencio total justo
    // en la acción de enviar la evidencia.
    try {
      final versionInstalada = await VersionApp.leer();
      final texto = 'Hola, la app Iron Body Gestión muestra los '
          'clientes en cero:\n\n'
          '• Versión: $versionInstalada\n'
          '• Usuario: ${AuthService().username}\n'
          '• Clientes que había: ${d.clientesPrevios}\n'
          '• Última sincronización buena: '
          '${textoUltimaSyncOk(d.ultimaSyncOk)}\n'
          '• Pendientes por subir: ${d.opsPendientes}\n'
          '• Fecha: ${isoHabana(ahoraHabana()).substring(0, 16)}\n';
      final url = Uri.parse(
          'https://wa.me/5358191577?text=${Uri.encodeComponent(texto)}');
      final ok =
          await launchUrl(url, mode: LaunchMode.externalApplication);
      if (!mounted) return;
      if (!ok) {
        mostrarSnack(context, 'No se pudo abrir WhatsApp',
            significado: SignificadoChip.error);
      }
    } catch (e) {
      AppLog.error('sync', 'diag_reportar_whatsapp_fallo', d: '$e');
      if (!mounted) return;
      mostrarSnack(
          context,
          'No se pudo preparar el reporte: ${mensajeErrorAmable(e)}',
          significado: SignificadoChip.error);
    }
  }

  Future<void> _marcarCorrecto() async {
    // Yunque R4-M3-5: apagar la alarma de espejo vacío es
    // decisión del dueño y queda en bitácora con actor —
    // antes cualquier usuario del teléfono compartido la
    // silenciaba para siempre sin dejar constancia, y el
    // próximo vacío real ya no tendría tarjeta.
    final auth = AuthService();
    if (!auth.isOwner) return;
    final ok = await DialogoApp.confirmar(
      context,
      titulo: '¿De verdad no hay clientes?',
      // P-GES-84: «marcar correcto» nombra la MAGNITUD —
      // cuántos clientes había antes del vacío.
      mensaje: 'Había ${_diag?.clientesPrevios ?? 0} clientes '
          'y ahora no hay ninguno. Solo confirma si TODOS se '
          'borraron a propósito. La app dejará de avisar de '
          'este vacío y tomará el cero como el estado bueno.',
      aceptar: 'Es correcto',
    );
    if (ok != true) return;
    // 1.50 (A1-25·d): el setMeta va protegido — si falla,
    // la alarma NO se apaga en pantalla (el _diag se
    // limpia solo tras persistir) y el fallo se dice y se
    // registra, no silencio justo en la acción de apagar
    // la alarma.
    try {
      await LocalDb.instance.setMeta('clientes_previos_buenos', '0');
    } catch (e) {
      AppLog.error('sync', 'espejo_marcar_correcto_fallo', d: '$e');
      if (!mounted) return;
      mostrarSnack(
          context,
          'No se pudo guardar la confirmación: '
          '${mensajeErrorAmable(e)}',
          significado: SignificadoChip.error);
      return;
    }
    AppLog.info('sync', 'espejo_vacio_marcado_correcto',
        d: 'actor=${auth.userId ?? 'sin_uid'} '
            'previos=${_diag?.clientesPrevios ?? 0}');
    if (!mounted) return;
    setState(() => _diag = null);
  }

  /// 1.28 (M1-C4): cifra destacada de la tarjeta (el dato
  /// grande arriba, su etiqueta pequeña debajo).
  Widget _cifra(BuildContext context, String valor, String etiqueta) {
    return Container(
      padding: const EdgeInsets.symmetric(
          horizontal: AppEspacio.md, vertical: AppEspacio.sm),
      decoration: BoxDecoration(
        color: AppColores.error.withValues(alpha: 0.06),
        borderRadius: BorderRadius.circular(AppRadio.md),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            valor,
            style: AppTexto.titulo
                .copyWith(color: AppColores.errorTexto(context)),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          Text(etiqueta, style: AppTexto.metadato),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final d = _diag;
    if (_falloEvaluar) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(
            AppEspacio.lg, AppEspacio.sm, AppEspacio.lg, 0),
        child: Tarjeta(
          child: Row(
            children: [
              Icon(Icons.error_outline_rounded,
                  color: AppColores.errorTexto(context)),
              const SizedBox(width: AppEspacio.sm),
              const Expanded(
                child: Text(
                  'No se pudo revisar el espejo de clientes.',
                  style: AppTexto.cuerpo,
                ),
              ),
              TextButton(
                // A1-22·d: apagado mientras una evaluación
                // corre — no se apilan lecturas del espejo.
                onPressed: _evaluando ? null : _evaluar,
                child: const Text('Reintentar'),
              ),
            ],
          ),
        ),
      );
    }
    // 1.53 (enjambre de sync, D10-10 CONFIRMADO): con el
    // espejo ya sano el diagnóstico se apaga (d == null) y la
    // tarjeta entera desaparecía — y con ella la palabra del
    // último rescate, que P-GES-84 manda dejar pintada. Si
    // hubo rescate, queda una nota breve con su veredicto
    // («Último rescate: parcial…») en vez del silencio.
    if (_cargado && d == null && _palabraRescate != null) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(
            AppEspacio.lg, AppEspacio.sm, AppEspacio.lg, 0),
        child: Tarjeta(
          child: Row(
            children: [
              Icon(Icons.info_outline_rounded,
                  color: AppColores.textoSecundario(context)),
              const SizedBox(width: AppEspacio.sm),
              Expanded(
                child: Text(
                  'Último rescate: $_palabraRescate.',
                  style: AppTexto.cuerpo
                      .copyWith(fontWeight: FontWeight.w600),
                ),
              ),
            ],
          ),
        ),
      );
    }
    if (!_cargado || d == null) return const SizedBox.shrink();
    final esDueno = AuthService().isOwner;
    return Padding(
      padding: const EdgeInsets.fromLTRB(
          AppEspacio.lg, AppEspacio.sm, AppEspacio.lg, 0),
      child: Container(
        decoration: BoxDecoration(
          color: AppColores.error.withValues(alpha: 0.08),
          borderRadius: BorderRadius.circular(AppRadio.lg),
          border: Border.all(
              color: AppColores.error.withValues(alpha: 0.45)),
        ),
        padding: const EdgeInsets.all(AppEspacio.lg),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // 1.28 (M1-C4): la tarjeta se lee de un vistazo —
            // causa en UNA frase primero, los dos datos como
            // CIFRAS destacadas y las acciones separadas por
            // importancia. Antes todo era texto corrido y el
            // «es correcto» era un botón más entre los demás.
            Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(AppEspacio.sm),
                  decoration: BoxDecoration(
                    color:
                        AppColores.error.withValues(alpha: 0.15),
                    shape: BoxShape.circle,
                  ),
                  child: const Icon(Icons.warning_amber_rounded,
                      color: AppColores.error, size: 22),
                ),
                const SizedBox(width: AppEspacio.md),
                Expanded(
                  child: Text(
                    'Los clientes aparecen en cero',
                    style: AppTexto.titulo.copyWith(
                        color: AppColores.errorTexto(context)),
                  ),
                ),
              ],
            ),
            const SizedBox(height: AppEspacio.md),
            // La causa probable, primero y en una frase.
            Text(
              d.causaProbable,
              style: AppTexto.cuerpo
                  .copyWith(fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: AppEspacio.md),
            // Los dos datos que importan, como cifras.
            Row(
              children: [
                Expanded(
                  child: _cifra(
                    context,
                    '${d.clientesPrevios}',
                    'clientes que había',
                  ),
                ),
                const SizedBox(width: AppEspacio.sm),
                Expanded(
                  child: _cifra(
                    context,
                    textoUltimaSyncOk(d.ultimaSyncOk),
                    'última bajada buena',
                  ),
                ),
              ],
            ),
            const SizedBox(height: AppEspacio.sm),
            Text(
              'Pendientes por subir en este teléfono: '
              '${d.opsPendientes}.',
              style: AppTexto.secundario,
            ),
            // P-GES-84: el veredicto del último rescate,
            // pintado en la tarjeta hasta la próxima sync.
            if (_palabraRescate != null) ...[
              const SizedBox(height: AppEspacio.sm),
              Text(
                'Último rescate: $_palabraRescate.',
                style: AppTexto.cuerpo
                    .copyWith(fontWeight: FontWeight.w600),
              ),
            ],
            const SizedBox(height: AppEspacio.md),
            Wrap(
              spacing: AppEspacio.sm,
              runSpacing: AppEspacio.sm,
              children: [
                // F2E-16 (resto): «Sincronizar ahora» se
                // presenta como en el Centro — BotonPrimario
                // de la casa, con la etiqueta cambiante
                // («Sincronizando…») y su estado de carga.
                BotonPrimario(
                  texto: _sincronizando
                      ? 'Sincronizando…'
                      : 'Sincronizar ahora',
                  icono: Icons.sync_rounded,
                  expandido: false,
                  cargando: _sincronizando,
                  onPressed: _sincronizando ? null : _sincronizar,
                ),
                if (esDueno)
                  OutlinedButton.icon(
                    // F2E-16: mientras sincroniza, las
                    // acciones vecinas se deshabilitan.
                    onPressed:
                        _sincronizando ? null : _exportarBitacora,
                    icon: const Icon(IconosCasa.descripcion),
                    label: const Text('Exportar bitácora'),
                  ),
                // F2E-16: «Reportar al dueño» no se pinta
                // en la sesión del propio dueño.
                if (!esDueno)
                  OutlinedButton.icon(
                    onPressed:
                        _sincronizando ? null : _reportarWhatsApp,
                    icon: const Icon(IconosCasa.chat),
                    label: const Text('Reportar al dueño'),
                  ),
              ],
            ),
            // Acción discreta y APARTE: declarar el vacío
            // legítimo no compite con las acciones de
            // rescate. Yunque R4-M3-5: solo el dueño la ve
            // (como Exportar bitácora): es su decisión y
            // queda en bitácora.
            if (esDueno) ...[
              const SizedBox(height: AppEspacio.xs),
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton(
                  onPressed: _marcarCorrecto,
                  style: TextButton.styleFrom(
                    foregroundColor:
                        AppColores.textoSecundario(context),
                    padding: const EdgeInsets.symmetric(
                        horizontal: AppEspacio.sm),
                    // F2E-15: fuera el mínimo expreso de
                    // 36 dp — el área tocable es 48 dp.
                    minimumSize: const Size(0, 48),
                  ),
                  child: const Text(
                      'Es correcto, se borraron a propósito'),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
