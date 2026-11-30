import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../services/diagnostic_service.dart';
import '../theme/app_theme.dart';

class DiagnosticsScreen extends StatefulWidget {
  const DiagnosticsScreen({super.key});

  @override
  State<DiagnosticsScreen> createState() => _DiagnosticsScreenState();
}

class _DiagnosticsScreenState extends State<DiagnosticsScreen> {
  final ScrollController _scrollController = ScrollController();
  String _selectedFilter = 'All';
  bool _isRectifying = false;
  String? _rectifyResult;

  @override
  void initState() {
    super.initState();
    DiagnosticService().refreshHealthStatus();
  }

  void _scrollToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scrollController.hasClients) {
        _scrollController.animateTo(
          _scrollController.position.maxScrollExtent,
          duration: const Duration(milliseconds: 300),
          curve: Curves.easeOut,
        );
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final diag = DiagnosticService();

    return Scaffold(
      backgroundColor: AppTheme.bgDeep,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        title: const Row(
          children: [
            Icon(Icons.monitor_heart_rounded, color: AppTheme.accentCyan, size: 20),
            SizedBox(width: 8),
            Expanded(
              child: Text(
                'Diagnostics & Logs',
                style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold),
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh_rounded, color: AppTheme.textSecondary),
            tooltip: 'Refresh Health',
            onPressed: () {
              diag.refreshHealthStatus();
              setState(() {});
            },
          ),
          IconButton(
            icon: const Icon(Icons.copy_rounded, color: AppTheme.accentCyan),
            tooltip: 'Copy All Logs',
            onPressed: () {
              final text = diag.logs.map((e) => e.toString()).join('\n');
              Clipboard.setData(ClipboardData(text: text));
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(content: Text('Diagnostic logs copied to clipboard!')),
              );
            },
          ),
          IconButton(
            icon: const Icon(Icons.delete_sweep_rounded, color: Colors.redAccent),
            tooltip: 'Clear Logs',
            onPressed: () => setState(() => diag.clearLogs()),
          ),
        ],
      ),
      body: AnimatedBuilder(
        animation: diag,
        builder: (context, _) {
          final logs = diag.logs.where((l) {
            if (_selectedFilter == 'All') return true;
            if (_selectedFilter == 'Errors') return l.level == LogLevel.error || l.level == LogLevel.warn;
            if (_selectedFilter == 'Wake') return l.tag.contains('WAKE') || l.tag.contains('KWS') || l.tag.contains('VAD');
            return true;
          }).toList();

          return Column(
            children: [
              // 1. Subsystem Health Matrix
              _buildHealthGrid(diag.subsystemHealth),

              // 2. Rectify Banner / Button
              _buildRectifyBar(),

              // 3. Filter Bar
              _buildFilterChips(),

              // 4. Live Terminal Console
              Expanded(
                child: Container(
                  margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: Colors.black.withOpacity(0.7),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: AppTheme.borderGlow.withOpacity(0.5), width: 0.8),
                  ),
                  child: logs.isEmpty
                      ? const Center(
                          child: Text(
                            'No log entries captured yet.',
                            style: TextStyle(color: AppTheme.textHint, fontSize: 13, fontFamily: 'monospace'),
                          ),
                        )
                      : ListView.builder(
                          controller: _scrollController,
                          itemCount: logs.length,
                          itemBuilder: (context, index) {
                            final item = logs[index];
                            return Padding(
                              padding: const EdgeInsets.symmetric(vertical: 2.5),
                              child: Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    item.timeFormatted,
                                    style: TextStyle(color: AppTheme.textHint.withOpacity(0.7), fontSize: 11, fontFamily: 'monospace'),
                                  ),
                                  const SizedBox(width: 8),
                                  Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                                    decoration: BoxDecoration(
                                      color: _badgeColor(item.level).withOpacity(0.15),
                                      borderRadius: BorderRadius.circular(4),
                                    ),
                                    child: Text(
                                      item.tag,
                                      style: TextStyle(color: _badgeColor(item.level), fontSize: 10, fontWeight: FontWeight.bold, fontFamily: 'monospace'),
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: Text(
                                      item.message,
                                      style: TextStyle(color: _textColor(item.level), fontSize: 12, height: 1.3, fontFamily: 'monospace'),
                                    ),
                                  ),
                                ],
                              ),
                            );
                          },
                        ),
                ),
              ),

              const SizedBox(height: 8),
            ],
          );
        },
      ),
    );
  }

  Widget _buildHealthGrid(Map<String, String> health) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      child: Wrap(
        spacing: 8,
        runSpacing: 8,
        children: health.entries.map((entry) {
          final isOk = entry.value.contains('OK') || entry.value.contains('Active') || entry.value.contains('Ready') || entry.value.contains('Online');
          return Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            decoration: BoxDecoration(
              color: isOk ? AppTheme.accentGreen.withOpacity(0.1) : Colors.orangeAccent.withOpacity(0.1),
              borderRadius: BorderRadius.circular(8),
              border: Border.all(
                color: isOk ? AppTheme.accentGreen.withOpacity(0.4) : Colors.orangeAccent.withOpacity(0.4),
                width: 0.8,
              ),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  isOk ? Icons.check_circle_rounded : Icons.info_outline_rounded,
                  color: isOk ? AppTheme.accentGreen : Colors.orangeAccent,
                  size: 13,
                ),
                const SizedBox(width: 5),
                Text(
                  '${entry.key}: ',
                  style: const TextStyle(color: AppTheme.textSecondary, fontSize: 11, fontWeight: FontWeight.bold),
                ),
                Text(
                  entry.value,
                  style: TextStyle(
                    color: isOk ? AppTheme.accentGreen : Colors.orangeAccent,
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          );
        }).toList(),
      ),
    );
  }

  Widget _buildRectifyBar() {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
      child: Column(
        children: [
          Row(
            children: [
              Expanded(
                child: ElevatedButton.icon(
                  onPressed: _isRectifying
                      ? null
                      : () async {
                          setState(() {
                            _isRectifying = true;
                            _rectifyResult = null;
                          });
                          final res = await DiagnosticService().autoDiagnoseAndRectify();
                          setState(() {
                            _isRectifying = false;
                            _rectifyResult = res;
                          });
                          _scrollToBottom();
                        },
                  icon: _isRectifying
                      ? const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.black))
                      : const Icon(Icons.bolt_rounded, size: 18),
                  label: Text(_isRectifying ? 'Self-Rectifying System...' : '⚡ Auto-Rectify System Faults'),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppTheme.accentCyan,
                    foregroundColor: Colors.black,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                    padding: const EdgeInsets.symmetric(vertical: 10),
                  ),
                ),
              ),
            ],
          ),
          if (_rectifyResult != null)
            Container(
              margin: const EdgeInsets.only(top: 6),
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: AppTheme.accentGreen.withOpacity(0.12),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: AppTheme.accentGreen.withOpacity(0.4), width: 0.8),
              ),
              child: Text(
                _rectifyResult!,
                style: const TextStyle(color: AppTheme.accentGreen, fontSize: 11.5, height: 1.3),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildFilterChips() {
    final filters = ['All', 'Errors', 'Wake'];
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
      child: Row(
        children: filters.map((f) {
          final isSelected = _selectedFilter == f;
          return Padding(
            padding: const EdgeInsets.only(right: 6),
            child: ChoiceChip(
              label: Text(f, style: TextStyle(fontSize: 11, color: isSelected ? Colors.black : AppTheme.textSecondary)),
              selected: isSelected,
              selectedColor: AppTheme.accentCyan,
              backgroundColor: Colors.white.withOpacity(0.05),
              onSelected: (_) => setState(() => _selectedFilter = f),
            ),
          );
        }).toList(),
      ),
    );
  }

  Color _badgeColor(LogLevel lvl) {
    switch (lvl) {
      case LogLevel.error:
        return Colors.redAccent;
      case LogLevel.warn:
        return Colors.orangeAccent;
      case LogLevel.success:
        return AppTheme.accentGreen;
      case LogLevel.info:
      default:
        return AppTheme.accentCyan;
    }
  }

  Color _textColor(LogLevel lvl) {
    switch (lvl) {
      case LogLevel.error:
        return Colors.red[300]!;
      case LogLevel.warn:
        return Colors.orange[200]!;
      case LogLevel.success:
        return AppTheme.accentGreen;
      case LogLevel.info:
      default:
        return Colors.white70;
    }
  }
}
