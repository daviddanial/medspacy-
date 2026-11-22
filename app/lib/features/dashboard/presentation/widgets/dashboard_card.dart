import 'package:flutter/material.dart';

/// Rounded pastel card from wireframe 1. Every card is tappable and opens its detailed report.
class DashboardCard extends StatelessWidget {
  const DashboardCard({
    super.key,
    required this.title,
    required this.icon,
    required this.color,
    required this.headline,
    this.lines = const [],
    this.onTap,
    this.headlineColor,
  });

  final String title;
  final IconData icon;
  final Color color;
  final String headline;
  final List<(String, String)> lines;
  final VoidCallback? onTap;
  final Color? headlineColor;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    return Card(
      color: color,
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(children: [
                Icon(icon, size: 22),
                const SizedBox(width: 8),
                Expanded(child: Text(title, style: t.titleMedium)),
                const Icon(Icons.chevron_right, size: 20, color: Colors.black45),
              ]),
              const SizedBox(height: 10),
              FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: Text(headline, style: t.headlineMedium?.copyWith(color: headlineColor)),
              ),
              for (final (label, value) in lines)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Row(children: [
                    Expanded(child: Text(label, style: t.bodySmall?.copyWith(color: Colors.black54))),
                    Text(value, style: t.bodySmall?.copyWith(fontWeight: FontWeight.w600)),
                  ]),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
