import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_tts/flutter_tts.dart';
import 'package:http/http.dart' as http;
import 'package:speech_to_text/speech_to_text.dart' as stt;

void main() {
  runApp(const BaraaApp());
}

enum ResponseLengthMode { concise, balanced, detailed }

class ChatMessage {
  final String role; // 'user' or 'assistant'
  final String text;
  final DateTime timestamp;

  ChatMessage({
    required this.role,
    required this.text,
    required this.timestamp,
  });
}

class DailyTask {
  final String id;
  String title;
  bool completed;

  DailyTask({
    required this.id,
    required this.title,
    this.completed = false,
  });
}

class BaraaApp extends StatelessWidget {
  const BaraaApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'البراء | Baraa AI',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        useMaterial3: true,
        colorSchemeSeed: const Color(0xFF0E7490),
        brightness: Brightness.light,
      ),
      darkTheme: ThemeData(
        useMaterial3: true,
        colorSchemeSeed: const Color(0xFF0E7490),
        brightness: Brightness.dark,
      ),
      home: const BaraaHomeScreen(),
    );
  }
}

class BaraaHomeScreen extends StatefulWidget {
  const BaraaHomeScreen({super.key});

  @override
  State<BaraaHomeScreen> createState() => _BaraaHomeScreenState();
}

class _BaraaHomeScreenState extends State<BaraaHomeScreen> {
  static const String _defaultApiKey = String.fromEnvironment(
    'GEMINI_API_KEY',
    defaultValue: '',
  );
  static const String _modelName = 'gemini-3.5-flash-lite';

  final TextEditingController _apiKeyController = TextEditingController(
    text: _defaultApiKey,
  );
  final TextEditingController _promptController = TextEditingController();
  final TextEditingController _taskController = TextEditingController();
  final ScrollController _scrollController = ScrollController();

  final FlutterTts _flutterTts = FlutterTts();
  final stt.SpeechToText _speechToText = stt.SpeechToText();

  final List<ChatMessage> _messages = <ChatMessage>[];
  final List<DailyTask> _tasks = <DailyTask>[
    DailyTask(id: '1', title: 'مراجعة مهام اليوم مع البراء'),
    DailyTask(id: '2', title: 'تمرين قراءة ونطق باللغة الإنجليزية'),
  ];

  ResponseLengthMode _lengthMode = ResponseLengthMode.balanced;
  bool _isLoading = false;
  bool _isListening = false;
  bool _speechAvailable = false;
  bool _isSpeaking = false;
  bool _autoSpeakReplies = false;
  String _localeId = 'ar_YE';

  final List> _sceneTemplates = >[
    {
      'title': 'ترتيب جدول اليوم',
      'subtitle': 'تقسيم المهام والأوقات بوضوح',
      'prompt':
          'رتب لي جدولاً عملياً لليوم مع أوقات مرنة وتذكير بأهم الأولويات.',
    },
    {
      'title': 'تدريب لغة إنجليزية',
      'subtitle': 'محادثة بسيطة وتصحيح لطيف',
      'prompt':
          'ابدأ معي محادثة بسيطة باللغة الإنجليزية للمبتدئين (مستوى A2) وصحح لي أخطائي بلطف مع الترجمة العربية.',
    },
    {
      'title': 'صياغة رسالة أو سيرة',
      'subtitle': 'كتابة واضحة واحترافية',
      'prompt':
          'ساعدني في صياغة رسالة احترافية مختصرة وواضحة توضح سرعة التعلم والجاهزية للعمل.',
    },
    {
      'title': 'شرح فكرة ببساطة',
      'subtitle': 'ملخص عملي خطوة بخطوة',
      'prompt':
          'اشرح لي الفكرة التالية بأسلوب بسيط وعملي مع أمثلة واضحة: ',
    },
  ];

  @override
  void initState() {
    super.initState();
    _initVoice();
    _messages.add(
      ChatMessage(
        role: 'assistant',
        text:
            'أهلاً بك في مساعد «البراء». يمكنك التحدث صوتياً، أو اختيار قالب جاهز، أو إدارة مهامك اليومية، مع الحفاظ على سياق الجلسة الحالية.',
        timestamp: DateTime.now(),
      ),
    );
  }

  Future<void> _initVoice() async {
    try {
      await _flutterTts.setLanguage('ar');
      await _flutterTts.setSpeechRate(0.48);
      await _flutterTts.setPitch(1.0);
      _flutterTts.setCompletionHandler(() {
        if (mounted) {
          setState(() {
            _isSpeaking = false;
          });
        }
      });
    } catch (_) {}

    try {
      final available = await _speechToText.initialize();
      if (mounted) {
        setState(() {
          _speechAvailable = available;
        });
      }
    } catch (_) {}
  }

  @override
  void dispose() {
    _apiKeyController.dispose();
    _promptController.dispose();
    _taskController.dispose();
    _scrollController.dispose();
    _flutterTts.stop();
    _speechToText.stop();
    super.dispose();
  }

  String get _effectiveApiKey {
    final entered = _apiKeyController.text.trim();
    if (entered.isNotEmpty) return entered;
    return _defaultApiKey.trim();
  }

  String _lengthInstruction() {
    switch (_lengthMode) {
      case ResponseLengthMode.concise:
        return 'اجعل ردك مختصراً ومباشراً في نقاط قليلة واضحة.';
      case ResponseLengthMode.balanced:
        return 'اجعل ردك متوازناً وواضحاً ومنظماً دون إطالة مملة.';
      case ResponseLengthMode.detailed:
        return 'قدم شرحاً تفصيلياً منظماً مع خطوات وأمثلة عملية.';
    }
  }

  String _systemInstruction() {
    final openTasks = _tasks
        .where((t) => !t.completed)
        .map((t) => '- ${t.title}')
        .join('\n');
    final taskSection = openTasks.isEmpty
        ? 'لا توجد مهام مفتوحة حالياً.'
        : 'المهام اليومية الحالية للمستخدم:\n$openTasks';

    return '''
أنت «البراء»، مساعد ذكي عملي ومفيد يتحدث العربية بوضوح ولباقة.
التزم بسياق المحادثة الحالية في هذه الجلسة.
${_lengthInstruction()}
$taskSection
''';
  }

  List> _buildConversationContents(
    String latestUserPrompt,
  ) {
    final contents = >[];

    final recentHistory = _messages.length > 10
        ? _messages.sublist(_messages.length - 10)
        : _messages;

    for (final msg in recentHistory) {
      contents.add({
        'role': msg.role == 'user' ? 'user' : 'model',
        'parts': [
          {'text': msg.text},
        ],
      });
    }

    if (contents.isEmpty ||
        contents.last['role'] != 'user' ||
        contents.last['parts'][0]['text'] != latestUserPrompt) {
      contents.add({
        'role': 'user',
        'parts': [
          {'text': latestUserPrompt},
        ],
      });
    }

    return contents;
  }

  Future<void> _sendMessage([String? overridePrompt]) async {
    final text = (overridePrompt ?? _promptController.text).trim();
    if (text.isEmpty || _isLoading) return;

    final apiKey = _effectiveApiKey;
    if (apiKey.isEmpty) {
      _showSnack('يرجى إدخال مفتاح Gemini API أولاً.');
      return;
    }

    if (overridePrompt == null) {
      _promptController.clear();
    }

    setState(() {
      _messages.add(
        ChatMessage(
          role: 'user',
          text: text,
          timestamp: DateTime.now(),
        ),
      );
      _isLoading = true;
    });
    _scrollToBottom();

    try {
      final uri = Uri.parse(
        'https://generativelanguage.googleapis.com/v1beta/models/$_modelName:generateContent?key=$apiKey',
      );

      final payload = {
        'systemInstruction': {
          'parts': [
            {'text': _systemInstruction()},
          ],
        },
        'contents': _buildConversationContents(text),
      };

      final response = await http.post(
        uri,
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode(payload),
      );

      if (response.statusCode >= 200 && response.statusCode < 300) {
        final decoded = jsonDecode(response.body) as Map<String, dynamic>;
        final candidates = decoded['candidates'] as List<dynamic>? ?? [];
        String replyText = 'لم أتمكن من استخراج نص من الرد.';

        if (candidates.isNotEmpty) {
          final first = candidates.first as Map<String, dynamic>;
          final content = first['content'] as Map<String, dynamic>?;
          final parts = content?['parts'] as List<dynamic>? ?? [];
          final combined = parts
              .map((p) => (p as Map<String, dynamic>)['text']?.toString() ?? '')
              .where((t) => t.isNotEmpty)
              .join('\n')
              .trim();
          if (combined.isNotEmpty) {
            replyText = combined;
          }
        }

        if (mounted) {
          setState(() {
            _messages.add(
              ChatMessage(
                role: 'assistant',
                text: replyText,
                timestamp: DateTime.now(),
              ),
            );
          });
        }

        if (_autoSpeakReplies) {
          await _speakText(replyText);
        }
      } else {
        String errDetail = 'رمز الحالة: ${response.statusCode}';
        try {
          final errJson = jsonDecode(response.body) as Map<String, dynamic>;
          final errObj = errJson['error'] as Map<String, dynamic>?;
          if (errObj?['message'] != null) {
            errDetail = errObj!['message'].toString();
          }
        } catch (_) {}

        if (mounted) {
          setState(() {
            _messages.add(
              ChatMessage(
                role: 'assistant',
                text: 'تعذر إكمال الطلب: $errDetail',
                timestamp: DateTime.now(),
              ),
            );
          });
        }
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _messages.add(
            ChatMessage(
              role: 'assistant',
              text: 'حدث خطأ في الاتصال بالشبكة: $e',
              timestamp: DateTime.now(),
            ),
          );
        });
      }
    } finally {
      if (mounted) {
        setState(() {
          _isLoading = false;
        });
      }
      _scrollToBottom();
    }
  }

  Future<void> _toggleListening() async {
    if (_isListening) {
      await _speechToText.stop();
      setState(() {
        _isListening = false;
      });
      return;
    }

    if (!_speechAvailable) {
      final ok = await _speechToText.initialize();
      setState(() {
        _speechAvailable = ok;
      });
      if (!ok) {
        _showSnack('خدمة التعرف على الصوت غير متاحة على هذا الجهاز.');
        return;
      }
    }

    setState(() {
      _isListening = true;
    });

    await _speechToText.listen(
      localeId: _localeId,
      onResult: (result) {
        if (!mounted) return;
        setState(() {
          _promptController.text = result.recognizedWords;
          _promptController.selection = TextSelection.fromPosition(
            TextPosition(offset: _promptController.text.length),
          );
          if (result.finalResult) {
            _isListening = false;
          }
        });
      },
    );
  }

  Future<void> _speakText(String text) async {
    final clean = text.trim();
    if (clean.isEmpty) return;

    if (_isSpeaking) {
      await _flutterTts.stop();
      setState(() {
        _isSpeaking = false;
      });
      return;
    }

    setState(() {
      _isSpeaking = true;
    });
    await _flutterTts.speak(clean);
  }

  void _clearSessionMemory() {
    setState(() {
      _messages.clear();
      _messages.add(
        ChatMessage(
          role: 'assistant',
          text: 'تم بدء جلسة جديدة ومسح ذاكرة المحادثة السابقة.',
          timestamp: DateTime.now(),
        ),
      );
    });
  }

  void _addTask() {
    final title = _taskController.text.trim();
    if (title.isEmpty) return;
    setState(() {
      _tasks.add(
        DailyTask(
          id: DateTime.now().microsecondsSinceEpoch.toString(),
          title: title,
        ),
      );
      _taskController.clear();
    });
  }

  void _openTasksSheet() {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (ctx, setModalState) {
            return Padding(
              padding: EdgeInsets.only(
                left: 16,
                right: 16,
                top: 16,
                bottom: MediaQuery.of(ctx).viewInsets.bottom + 16,
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Text(
                    'إدارة المهام اليومية',
                    style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: _taskController,
                          decoration: const InputDecoration(
                            hintText: 'أضف مهمة جديدة...',
                            border: OutlineInputBorder(),
                            isDense: true,
                          ),
                          onSubmitted: (_) {
                            _addTask();
                            setModalState(() {});
                          },
                        ),
                      ),
                      const SizedBox(width: 8),
                      FilledButton(
                        onPressed: () {
                          _addTask();
                          setModalState(() {});
                        },
                        child: const Text('إضافة'),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxHeight: 280),
                    child: ListView.builder(
                      shrinkWrap: true,
                      itemCount: _tasks.length,
                      itemBuilder: (context, index) {
                        final task = _tasks[index];
                        return CheckboxListTile(
                          value: task.completed,
                          title: Text(
                            task.title,
                            style: TextStyle(
                              decoration: task.completed
                                  ? TextDecoration.lineThrough
                                  : null,
                            ),
                          ),
                          secondary: IconButton(
                            icon: const Icon(Icons.delete_outline),
                            onPressed: () {
                              setState(() {
                                _tasks.removeAt(index);
                              });
                              setModalState(() {});
                            },
                          ),
                          onChanged: (val) {
                            setState(() {
                              task.completed = val ?? false;
                            });
                            setModalState(() {});
                          },
                        );
                      },
                    ),
                  ),
                ],
              ),
            );
          },
        );
      },
    );
  }

  void _openSettingsSheet() {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (ctx, setModalState) {
            return Padding(
              padding: EdgeInsets.only(
                left: 16,
                right: 16,
                top: 16,
                bottom: MediaQuery.of(ctx).viewInsets.bottom + 16,
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Text(
                    'إعدادات البراء',
                    style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: _apiKeyController,
                    obscureText: true,
                    decoration: const InputDecoration(
                      labelText: 'مفتاح Gemini API',
                      hintText: 'AIza...',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 12),
                  DropdownButtonFormField<String>(
                    value: _localeId,
                    decoration: const InputDecoration(
                      labelText: 'لغة الاستماع الصوتي',
                      border: OutlineInputBorder(),
                    ),
                    items: const [
                      DropdownMenuItem(
                        value: 'ar_YE',
                        child: Text('العربية (اليمن)'),
                      ),
                      DropdownMenuItem(
                        value: 'ar_SA',
                        child: Text('العربية (السعودية)'),
                      ),
                      DropdownMenuItem(
                        value: 'en_US',
                        child: Text('English (US)'),
                      ),
                    ],
                    onChanged: (val) {
                      if (val == null) return;
                      setState(() {
                        _localeId = val;
                      });
                      setModalState(() {});
                    },
                  ),
                  const SizedBox(height: 8),
                  SwitchListTile(
                    title: const Text('نطق الردود تلقائياً'),
                    value: _autoSpeakReplies,
                    onChanged: (val) {
                      setState(() {
                        _autoSpeakReplies = val;
                      });
                      setModalState(() {});
                    },
                  ),
                  const SizedBox(height: 8),
                  FilledButton(
                    onPressed: () {
                      setState(() {});
                      Navigator.of(ctx).pop();
                    },
                    child: const Text('حفظ'),
                  ),
                ],
              ),
            );
          },
        );
      },
    );
  }

  void _showSnack(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message)),
    );
  }

  void _scrollToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scrollController.hasClients) {
        _scrollController.animateTo(
          _scrollController.position.maxScrollExtent + 120,
          duration: const Duration(milliseconds: 250),
          curve: Curves.easeOut,
        );
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final openTasksCount = _tasks.where((t) => !t.completed).length;

    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('البراء | Baraa AI'),
          actions: [
            IconButton(
              tooltip: 'المهام اليومية',
              onPressed: _openTasksSheet,
              icon: Badge(
                isLabelVisible: openTasksCount > 0,
                label: Text('$openTasksCount'),
                child: const Icon(Icons.checklist_rounded),
              ),
            ),
            IconButton(
              tooltip: 'مسح ذاكرة الجلسة',
              onPressed: _clearSessionMemory,
              icon: const Icon(Icons.delete_sweep_outlined),
            ),
            IconButton(
              tooltip: 'الإعدادات',
              onPressed: _openSettingsSheet,
              icon: const Icon(Icons.settings_outlined),
            ),
          ],
        ),
        body: Column(
          children: [
            if (_effectiveApiKey.isEmpty)
              MaterialBanner(
                content: const Text(
                  'لم يتم ضبط مفتاح Gemini API بعد. افتح الإعدادات لإدخاله.',
                ),
                actions: [
                  TextButton(
                    onPressed: _openSettingsSheet,
                    child: const Text('الإعدادات'),
                  ),
                ],
              ),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              child: Row(
                children: [
                  const Text(
                    'طول الرد:',
                    style: TextStyle(fontWeight: FontWeight.w600),
                  ),
                  const SizedBox(width: 8),
                  ChoiceChip(
                    label: const Text('مختصر'),
                    selected: _lengthMode == ResponseLengthMode.concise,
                    onSelected: (_) => setState(
                      () => _lengthMode = ResponseLengthMode.concise,
                    ),
                  ),
                  const SizedBox(width: 6),
                  ChoiceChip(
                    label: const Text('متوازن'),
                    selected: _lengthMode == ResponseLengthMode.balanced,
                    onSelected: (_) => setState(
                      () => _lengthMode = ResponseLengthMode.balanced,
                    ),
                  ),
                  const SizedBox(width: 6),
                  ChoiceChip(
                    label: const Text('مفصل'),
                    selected: _lengthMode == ResponseLengthMode.detailed,
                    onSelected: (_) => setState(
                      () => _lengthMode = ResponseLengthMode.detailed,
                    ),
                  ),
                ],
              ),
            ),
            SizedBox(
              height: 82,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 12),
                itemCount: _sceneTemplates.length,
                separatorBuilder: (_, __) => const SizedBox(width: 8),
                itemBuilder: (context, index) {
                  final tpl = _sceneTemplates[index];
                  return SizedBox(
                    width: 175,
                    child: Card(
                      clipBehavior: Clip.antiAlias,
                      child: InkWell(
                        onTap: () {
                          final prompt = tpl['prompt'] ?? '';
                          if (prompt.endsWith(': ')) {
                            _promptController.text = prompt;
                            _promptController.selection =
                                TextSelection.fromPosition(
                              TextPosition(offset: prompt.length),
                            );
                          } else {
                            _sendMessage(prompt);
                          }
                        },
                        child: Padding(
                          padding: const EdgeInsets.all(10),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Text(
                                tpl['title'] ?? '',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                tpl['subtitle'] ?? '',
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: Theme.of(context).textTheme.bodySmall,
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
            const Divider(height: 1),
            Expanded(
              child: ListView.builder(
                controller: _scrollController,
                padding: const EdgeInsets.all(12),
                itemCount: _messages.length + (_isLoading ? 1 : 0),
                itemBuilder: (context, index) {
                  if (index == _messages.length) {
                    return const Align(
                      alignment: Alignment.centerRight,
                      child: Padding(
                        padding: EdgeInsets.symmetric(vertical: 8),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            ),
                            SizedBox(width: 8),
                            Text('البراء يكتب الرد...'),
                          ],
                        ),
                      ),
                    );
                  }

                  final msg = _messages[index];
                  final isUser = msg.role == 'user';
                  final scheme = Theme.of(context).colorScheme;

                  return Align(
                    alignment: isUser
                        ? Alignment.centerLeft
                        : Alignment.centerRight,
                    child: Container(
                      constraints: BoxConstraints(
                        maxWidth: MediaQuery.of(context).size.width * 0.82,
                      ),
                      margin: const EdgeInsets.symmetric(vertical: 6),
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: isUser
                            ? scheme.primaryContainer
                            : scheme.surfaceContainerHighest,
                        borderRadius: BorderRadius.circular(14),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          SelectableText(msg.text),
                          if (!isUser)
                            Align(
                              alignment: Alignment.centerLeft,
                              child: IconButton(
                                visualDensity: VisualDensity.compact,
                                tooltip: 'قراءة الرد صوتياً',
                                onPressed: () => _speakText(msg.text),
                                icon: Icon(
                                  _isSpeaking
                                      ? Icons.stop_circle_outlined
                                      : Icons.volume_up_outlined,
                                  size: 20,
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  );
                },
              ),
            ),
            SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(10, 6, 10, 10),
                child: Row(
                  children: [
                    IconButton.filledTonal(
                      tooltip: _isListening ? 'إيقاف الاستماع' : 'تحدث صوتياً',
                      onPressed: _toggleListening,
                      icon: Icon(
                        _isListening ? Icons.mic_off : Icons.mic,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: TextField(
                        controller: _promptController,
                        minLines: 1,
                        maxLines: 4,
                        decoration: const InputDecoration(
                          hintText: 'اكتب رسالتك إلى البراء...',
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.all(Radius.circular(20)),
                          ),
                          contentPadding: EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 10,
                          ),
                        ),
                        onSubmitted: (_) => _sendMessage(),
                      ),
                    ),
                    const SizedBox(width: 8),
                    IconButton.filled(
                      tooltip: 'إرسال',
                      onPressed: _isLoading ? null : () => _sendMessage(),
                      icon: const Icon(Icons.send_rounded),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
