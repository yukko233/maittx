import 'package:flutter/material.dart';

class ErrorBoundary extends StatefulWidget {
  final Widget child;
  final Function(Object error, StackTrace stackTrace)? onError;

  const ErrorBoundary({super.key, required this.child, this.onError});

  @override
  State<ErrorBoundary> createState() => _ErrorBoundaryState();
}

class _ErrorBoundaryState extends State<ErrorBoundary> {
  Object? _error;
  bool _disposed = false; // 添加销毁标记

  @override
  void initState() {
    super.initState();
    // 设置错误处理
    FlutterError.onError = (FlutterErrorDetails details) {
      if (_disposed || !mounted) return; // 检查组件是否已销毁

      setState(() {
        _error = details.exception;
      });

      if (widget.onError != null) {
        widget.onError!(details.exception, details.stack ?? StackTrace.current);
      }
    };
  }

  @override
  void dispose() {
    _disposed = true; // 标记组件已销毁
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_error != null) {
      // 如果是鼠标事件相关的错误，忽略并显示子组件
      if (_error.toString().contains('mouse_tracker.dart') ||
          _error.toString().contains('PointerAddedEvent') ||
          _error.toString().contains('PointerRemovedEvent')) {
        return widget.child;
      }

      // 其他错误显示错误界面
      return Scaffold(
        body: Center(
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              const Icon(Icons.error_outline, size: 64, color: Colors.red),
              const SizedBox(height: 16),
              const Text(
                '发生错误',
                style: TextStyle(fontSize: 24, fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 8),
              Text(
                _error.toString(),
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 16),
              ),
              const SizedBox(height: 16),
              ElevatedButton(
                onPressed: () {
                  if (mounted) {
                    setState(() {
                      _error = null;
                    });
                  }
                },
                child: const Text('重试'),
              ),
            ],
          ),
        ),
      );
    }

    return widget.child;
  }
}
