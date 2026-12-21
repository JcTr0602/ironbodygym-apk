// lib/ui/dialogo_medicion.dart
// 1.50 (B2b-11): EL diálogo de medición de la casa — uno
// solo para la tarjeta de Medidas de la ficha y para la
// pestaña de Progreso. Antes había dos (_DialogoRegistrar
// Medida con las 7 métricas y sin notas; _DialogoMedicion
// con 4 campos, notas y peso exigido) y divergían en
// validación y en forma. Este widget es dueño de sus
// controladores (regla de la casa) y valida DENTRO, con
// lo tecleado intacto: parseo con descarte NOMBRADO
// (D-B1-08), vacío, peso exigido si el flujo lo pide y
// rangos de kMetricasMedicion (validarMedicion).
import 'package:flutter/material.dart';

import '../mediciones_cliente.dart';
import 'componentes.dart';
import 'diseno.dart';

/// Resultado del diálogo unificado: las medidas válidas
/// ya parseadas, las notas (si el flujo las pide) y los
/// NOMBRES de los campos cuyo texto no parseó.
class ResultadoDialogoMedicion {
  final Map<String, double> medidas;
  final String notas;
  final List<String> descartadas;
  // 20×20 T3 · S03-163: el TEXTO crudo de cada campo
  // descartado — quien llama puede reabrir el diálogo
  // con ese texto puesto para corregirlo sin teclear
  // todo de nuevo.
  final Map<String, String> descartadasTexto;
  const ResultadoDialogoMedicion(this.medidas, this.notas,
      this.descartadas,
      [this.descartadasTexto = const {}]);
}

/// Diálogo único de medición. [campos] son las claves de
/// kMetricasMedicion a mostrar, en orden; [iniciales] los
/// valores precargados (edición); [exigePeso] hace del
/// peso campo requerido; [conNotas] añade el campo de
/// notas con [notasIniciales].
class DialogoMedicionUnificado extends StatefulWidget {
  final String titulo;
  final List<String> campos;
  final Map<String, double> iniciales;
  final bool exigePeso;
  final bool conNotas;
  final String notasIniciales;
  final String? ayuda;
  // S03-163: textos crudos precargados (mandan sobre
  // [iniciales]) y un error ya puesto al abrir — la
  // reapertura para corregir lo descartado.
  final Map<String, String> inicialesTexto;
  final String? errorInicial;

  const DialogoMedicionUnificado({
    super.key,
    required this.titulo,
    required this.campos,
    this.iniciales = const {},
    this.exigePeso = false,
    this.conNotas = false,
    this.notasIniciales = '',
    this.ayuda,
    this.inicialesTexto = const {},
    this.errorInicial,
  });

  @override
  State<DialogoMedicionUnificado> createState() =>
      _DialogoMedicionUnificadoState();
}

class _DialogoMedicionUnificadoState
    extends State<DialogoMedicionUnificado> {
  late final _ctrls = <String, TextEditingController>{
    for (final k in widget.campos)
      k: TextEditingController(
          text: widget.inicialesTexto[k] ??
              widget.iniciales[k]?.toString() ??
              ''),
  };
  late final _notasCtrl =
      TextEditingController(text: widget.notasIniciales);
  late String? _error = widget.errorInicial;

  @override
  void dispose() {
    for (final c in _ctrls.values) {
      c.dispose();
    }
    _notasCtrl.dispose();
    super.dispose();
  }

  void _guardar() {
    final medidas = <String, double>{};
    final descartadas = <String>[];
    final descartadasTexto = <String, String>{};
    for (final e in _ctrls.entries) {
      final txt = e.value.text.trim().replaceAll(',', '.');
      if (txt.isEmpty) continue;
      final v = double.tryParse(txt);
      if (v != null) {
        medidas[e.key] = v;
      } else {
        descartadas.add(nombreMetrica(e.key));
        descartadasTexto[e.key] = e.value.text;
      }
    }
    if (widget.exigePeso && !medidas.containsKey('peso_kg')) {
      setState(() => _error = descartadas.contains('Peso')
          ? 'Revisa Peso: el valor no es un número.'
          : 'El peso es requerido y debe ser un número.');
      return;
    }
    if (medidas.isEmpty) {
      setState(() => _error = descartadas.isEmpty
          ? 'Escribe al menos una medida.'
          : 'Revisa ${descartadas.join(', ')}: el valor no es un número.');
      return;
    }
    final errorRango = validarMedicion(medidas);
    if (errorRango != null) {
      setState(() => _error = errorRango);
      return;
    }
    Navigator.pop(context,
        ResultadoDialogoMedicion(
            medidas, _notasCtrl.text, descartadas, descartadasTexto));
  }

  @override
  Widget build(BuildContext context) {
    return DialogoApp(
      titulo: widget.titulo,
      iconoTitulo: Icons.straighten_rounded,
      contenido: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (widget.ayuda != null) ...[
            Text(widget.ayuda!, style: AppTexto.secundario),
            const SizedBox(height: 8),
          ],
          for (final k in widget.campos) ...[
            TextField(
              controller: _ctrls[k],
              autofocus: k == widget.campos.first,
              textInputAction: TextInputAction.next,
              keyboardType:
                  const TextInputType.numberWithOptions(decimal: true),
              onChanged: (_) {
                if (_error != null) setState(() => _error = null);
              },
              decoration: InputDecoration(
                labelText: '${nombreMetrica(k)} '
                    '(${kMetricasMedicion[k]?.unidad ?? ''})'
                    '${widget.exigePeso && k == 'peso_kg' ? ' *' : ''}',
              ),
            ),
            const SizedBox(height: 8),
          ],
          if (widget.conNotas)
            TextField(
              controller: _notasCtrl,
              textInputAction: TextInputAction.done,
              onSubmitted: (_) => _guardar(),
              maxLines: 2,
              decoration: const InputDecoration(labelText: 'Notas'),
            ),
          if (_error != null) ...[
            const SizedBox(height: 8),
            Align(
              alignment: Alignment.centerLeft,
              child: Text(_error!,
                  style: AppTexto.metadato.copyWith(
                      color: AppColores.errorTexto(context))),
            ),
          ],
        ],
      ),
      acciones: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancelar'),
        ),
        BotonPrimario(
          texto: 'Guardar',
          onPressed: _guardar,
          expandido: false,
        ),
      ],
    );
  }
}
