// lib/ui/plantilla_sistema.dart (Gestión)
// F3B-28 (1.48, E-F3B-SIS): la plantilla de lectura en
// 4 niveles de las pantallas de sistema — Salud,
// Reparar, Mantenimiento y Errores comparten esqueleto
// para que el dueño lea cualquiera de ellas igual:
//
// 1. VEREDICTO: una frase con su frescura («Foto de las
//    09:41») — qué pasa, dicho una vez y primero.
// 2. TU SIGUIENTE ACCIÓN: cero o UNA acción primaria.
//    Nunca dos primarias compitiendo en la misma vista.
// 3. HALLAZGOS por gravedad: solo grupos con datos —
//    un grupo en cero no se pinta (cero filas vacías).
// 4. TÉCNICO PLEGADO: herramientas y detalle técnico
//    al final, bajo un solo pliegue cerrado.
//
// Las piezas de esta plantilla son la superficie común;
// cada pantalla aporta su veredicto y sus hallazgos con
// sus datos de siempre — ni la lógica de sync ni los
// motores se tocan.
import 'package:flutter/material.dart';

import 'componentes.dart';
import 'diseno.dart';

/// Nivel 2 de la plantilla: el bloque «Tu siguiente
/// acción» con UNA sola primaria a ancho completo.
/// La pantalla solo lo pinta cuando hay acción: con
/// cero acciones el bloque no existe (nivel cumplido
/// por ausencia, no por un botón deshabilitado).
class AccionSiguienteSistema extends StatelessWidget {
  final IconData icono;
  final String etiqueta;
  final VoidCallback? onAccion;

  const AccionSiguienteSistema({
    super.key,
    required this.icono,
    required this.etiqueta,
    required this.onAccion,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Text('Tu siguiente acción', style: AppTexto.subtitulo),
        const SizedBox(height: AppEspacio.sm),
        FilledButton.icon(
          onPressed: onAccion,
          icon: Icon(icono),
          label: Text(etiqueta),
          style: FilledButton.styleFrom(
            minimumSize: const Size.fromHeight(52),
          ),
        ),
      ],
    );
  }
}

/// Nivel 4 de la plantilla: las herramientas y el
/// detalle técnico, plegados al final bajo un único
/// pliegue CERRADO. Lo que el dueño necesita para
/// decidir vive en los niveles 1–3; esto es para
/// cuando quiere mirar debajo.
class DetalleTecnicoSistema extends StatelessWidget {
  final List<Widget> hijos;
  final String titulo;

  const DetalleTecnicoSistema({
    super.key,
    required this.hijos,
    this.titulo = 'Detalle técnico y herramientas',
  });

  @override
  Widget build(BuildContext context) {
    return Tarjeta(
      padding: const EdgeInsets.symmetric(
          horizontal: AppEspacio.lg, vertical: AppEspacio.xs),
      child: ExpansionTile(
        tilePadding: EdgeInsets.zero,
        childrenPadding:
            const EdgeInsets.only(bottom: AppEspacio.sm),
        title: Text(titulo, style: AppTexto.cuerpo),
        children: hijos,
      ),
    );
  }
}

/// Nivel 3 de la plantilla: ¿un grupo de hallazgos se
/// pinta? Solo si trae datos — la gravedad sin elementos
/// no ocupa ni una línea. Pura: las pantallas la usan
/// para componer sus grupos por gravedad.
bool grupoHallazgosVisible(int elementos) => elementos > 0;
