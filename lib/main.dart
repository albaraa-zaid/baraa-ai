import 'dart:convert';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_tts/flutter_tts.dart';
import 'package:http/http.dart' as http;
import 'package:image_picker/image_picker.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:speech_to_text/speech_to_text.dart' as stt;

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  SystemChrome.setSystemUIOverlayStyle(
    const SystemUiOverlayStyle(statusBarColor: Colors.transparent),
  );
  runApp(const BaraaApp());
}

enum ResponseLengthMode { concise, balanced, detailed }

class ChatMessage {
  final String role;
  final String text;
  final String? imageBase64;
  final bool isGeneratedImage;
  final DateTime timestamp;

  ChatMessage({
    required this.role,
    required this.text,
    this.imageBase64,
    this.isGeneratedImage = false,
    required this.timestamp,
  });

  Map<String, dynamic> toJson() => {
        'role': role,
        'text': text,
        'imageBase64': imageBase64,
        'isGeneratedImage': isGeneratedImage,
        'timestamp': timestamp.toIso8601String(),
      };

  factory ChatMessage.fromJson(dynamic json) {
    return ChatMessage(
      role: json['role']?.toString() ?? 'assistant',
      text: json['text']?.toString() ?? '',
      imageBase64: json['imageBase64']?.toString(),
      isGeneratedImage: json['isGeneratedImage'] == true,
      timestamp: DateTime.tryParse(json['timestamp']?.toString() ?? '') ??
          DateTime.now(),
    );
  }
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

  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'completed': completed,
      };

  factory DailyTask.fromJson(dynamic json) {
    return DailyTask(
      id: json['id']?.toString() ?? '',
      title: json['title']?.toString() ?? '',
      completed: json['completed'] == true,
    );
  }
}

class BaraaApp extends StatelessWidget {
  const BaraaApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'البراء | Baraa AI',
      debugShowCheckedModeBanner: false,
      themeMode: ThemeMode.dark,
      darkTheme: ThemeData(
        useMaterial3: true,
        brightness: Brightness.dark,
        scaffoldBackgroundColor: const Color(0xFF070D19),
        colorScheme: ColorScheme.fromSeed(
          seedColor: const Color(0xFF00E5FF),
          brightness: Brightness.dark,
          surface: const Color(0xFF0F172A),
        ),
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
  static const String _prefApiKey = 'baraa_api_key_v2';
  static const String _prefMessages = 'baraa_messages_v2';
  static const String _prefTasks = 'baraa_tasks_v2';
  static const String _prefLocale = 'baraa_locale_v2';
  static const String _prefAutoSpeak = 'baraa_autospeak_v2';

  static const String _chatModel = 'gemini-3.5-flash-lite';
  static const String _imageModel = 'imagen-3.0-generate-002';

  final TextEditingController _apiKeyController = TextEditingController(
    text: _defaultApiKey,
  );
  final TextEditingController _promptController = TextEditingController();
  final TextEditingController _taskController = TextEditingController();
  final ScrollController _scrollController = ScrollController();

  final FlutterTts _flutterTts = FlutterTts();
  final stt.SpeechToText _speechToText = stt.SpeechToText();
  final ImagePicker _imagePicker = ImagePicker();

  final List<ChatMessage> _messages = [];
  final List<DailyTask> _tasks = [
    DailyTask(id: '1', title: 'مراجعة مهام اليوم مع البراء'),
    DailyTask(id: '2', title: 'تمرين قراءة ونطق باللغة الإنجليزية'),
  ];

  ResponseLengthMode _lengthMode = ResponseLengthMode.balanced;
  bool _isLoading = false;
  String _loadingLabel = 'البراء يفكر...';
  bool _isListening = false;
  bool _speechAvailable = false;
  bool _isSpeaking = false;
  bool _autoSpeakReplies = false;
  bool _imageGenMode = false;
  String _localeId = 'ar_YE';
  String? _pendingImageBase64;

  final _sceneTemplates = [
    {
      'title': 'رسم صورة بالخيال',
      'subtitle': 'توليد صورة فنية عالية الدقة',
      'isImage': 'true',
      'prompt': 'منظر طبيعي خيالي لجبال اليمن وقت الغروب مع أضواء ذهبية',
    },
    {
      'title': 'تدريب لغة إنجليزية',
      'subtitle': 'محادثة A2 وتصحيح النطق',
      'isImage': 'false',
      'prompt':
          'ابدأ معي محادثة عملية باللغة الإنجليزية لمستوى A2 وصحح لي بلطف مع الترجمة العربية.',
    },
    {
      'title': 'ترتيب جدول اليوم',
      'subtitle': 'تنظيم ذكي للأولويات',
      'isImage': 'false',
      'prompt':
          'رتب لي جدولاً عملياً لليوم بناءً على مهامي الحالية مع نصائح لزيادة التركيز.',
    },
    {
      'title': 'صياغة احترافية',
      'subtitle': 'رسائل وسيرة ذاتية مقنعة',
      'isImage': 'false',
      'prompt':
          'ساعدني في صياغة رسالة احترافية مقنعة تبرز سرعة التعلم والالتزام بالعمل: ',
    },
  ];

  @override
  void initState() {
    super.initState();
    _loadAllPersistentData();
    _initVoice();
  }

  Future<void> _loadAllPersistentData() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final savedKey = prefs.getString(_prefApiKey)?.trim() ?? '';
      final savedLocale = prefs.getString(_prefLocale);
      final savedAutoSpeak = prefs.getBool(_prefAutoSpeak);
      final savedMessagesRaw = prefs.getString(_prefMessages);
      final savedTasksRaw = prefs.getString(_prefTasks);

      if (!mounted) return;
      setState(() {
        if (savedKey.isNotEmpty && _apiKeyController.text.trim().isEmpty) {
          _apiKeyController.text = savedKey;
        }
        if (savedLocale != null && savedLocale.isNotEmpty) {
          _localeId = savedLocale;
        }
        if (savedAutoSpeak != null) {
          _autoSpeakReplies = savedAutoSpeak;
        }
        if (savedTasksRaw != null && savedTasksRaw.isNotEmpty) {
          final decodedTasks = jsonDecode(savedTasksRaw);
          if (decodedTasks is List) {
            _tasks.clear();
            for (final item in decodedTasks) {
              _tasks.add(DailyTask.fromJson(item));
            }
          }
        }
        if (savedMessagesRaw != null && savedMessagesRaw.isNotEmpty) {
          final decodedMsgs = jsonDecode(savedMessagesRaw);
          if (decodedMsgs is List && decodedMsgs.isNotEmpty) {
            _messages.clear();
            for (final item in decodedMsgs) {
              _messages.add(ChatMessage.fromJson(item));
            }
          }
        }
        if (_messages.isEmpty) {
          _messages.add(
            ChatMessage(
              role: 'assistant',
              text:
                  'أهلاً بك في «البراء» المطور. أستطيع الآن فهم لهجتك، تذكر محادثاتنا ومهامك، تحليل صورك، وحتى رسم الصور لك!',
              timestamp: DateTime.now(),
            ),
          );
        }
      });
      _scrollToBottom();
    } catch (_) {
      if (_messages.isEmpty && mounted) {
        setState(() {
          _messages.add(
            ChatMessage(
              role: 'assistant',
              text: 'أهلاً بك في مساعد «البراء». كيف أساعدك اليوم؟',
              timestamp: DateTime.now(),
            ),
          );
        });
      }
    }
  }

  Future<void> _savePersistentState() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final trimmedKey = _apiKeyController.text.trim();
      if (trimmedKey.isNotEmpty) {
        await prefs.setString(_prefApiKey, trimmedKey);
      }
      await prefs.setString(_prefLocale, _localeId);
      await prefs.setBool(_prefAutoSpeak, _autoSpeakReplies);

      final tasksJson = jsonEncode(_tasks.map((t) => t.toJson()).toList());
      await prefs.setString(_prefTasks, tasksJson);

      final recentToSave = _messages.length > 30
          ? _messages.sublist(_messages.length - 30)
          : _messages;
      final msgsJson = jsonEncode(recentToSave.map((m) => m.toJson()).toList());
      await prefs.setString(_prefMessages, msgsJson);
    } catch (_) {}
  }

  Future<void> _initVoice() async {
    try {
      await _flutterTts.setLanguage('ar');
      await _flutterTts.setSpeechRate(0.5);
      await _flutterTts.setPitch(1.02);
      _flutterTts.setCompletionHandler(() {
        if (mounted) {
          setState(() => _isSpeaking = false);
        }
      });
    } catch (_) {}

    try {
      final available = await _speechToText.initialize();
      if (mounted) {
        setState(() => _speechAvailable = available);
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
        return 'اجعل إجابتك مركزة ومباشرة في نقاط قصيرة وسريعة القراءة.';
      case ResponseLengthMode.balanced:
        return 'قدم إجابة متوازنة وواضحة تجمع بين الدقة والاختصار.';
      case ResponseLengthMode.detailed:
        return 'قدم شرحاً عميقاً ومنظماً مع خطوات عملية وأمثلة واضحة.';
    }
  }

  String _systemInstruction() {
    final openTasks = _tasks
        .where((t) => !t.completed)
        .map((t) => '- ${t.title}')
        .join('\n');
    final taskSection = openTasks.isEmpty
        ? 'لا توجد مهام غير مكتملة حالياً.'
        : 'المهام اليومية الحالية للمستخدم:\n$openTasks';

    return '''
أنت «البراء»، مساعد ذكي متقدم سريع البديهة وواسع المعرفة.
قواعد الذكاء والتفاعل:
1. افهم سياق الحديث بدقة عالية واربط الأسئلة الجديدة بما سبق في المحادثة دون تكرار ممل.
2. ادعم اللغة العربية الفصحى وجميع اللهجات العربية (اليمنية، الخليجية، الشامية، المصرية) وكذلك الإنجليزية بطبيعية تامة، وتكيّف مع أسلوب المستخدم ولهجته.
3. إذا أرفق المستخدم صورة، حلل تفاصيلها بدقة وأجب عن سؤاله بوضوح.
4. ${_lengthInstruction()}
$taskSection
''';
  }

  List<dynamic> _buildConversationContents(
    String latestUserPrompt,
    String? latestImageBase64,
  ) {
    final contents = <dynamic>[];

    final recentHistory = _messages.length > 20
        ? _messages.sublist(_messages.length - 20)
        : _messages;

    for (final msg in recentHistory) {
      if (msg.isGeneratedImage) continue;
      final parts = <dynamic>[];
      if (msg.text.isNotEmpty) {
        parts.add({'text': msg.text});
      }
      if (msg.imageBase64 != null && msg.imageBase64!.isNotEmpty) {
        parts.add({
          'inlineData': {
            'mimeType': 'image/jpeg',
            'data': msg.imageBase64,
          },
        });
      }
      if (parts.isNotEmpty) {
        contents.add({
          'role': msg.role == 'user' ? 'user' : 'model',
          'parts': parts,
        });
      }
    }

    final currentParts = <dynamic>[];
    if (latestUserPrompt.isNotEmpty) {
      currentParts.add({'text': latestUserPrompt});
    }
    if (latestImageBase64 != null && latestImageBase64.isNotEmpty) {
      currentParts.add({
        'inlineData': {
          'mimeType': 'image/jpeg',
          'data': latestImageBase64,
        },
      });
    }

    contents.add({
      'role': 'user',
      'parts': currentParts,
    });

    return contents;
  }

  Future<void> _pickImage(ImageSource source) async {
    try {
      final picked = await _imagePicker.pickImage(
        source: source,
        maxWidth: 1280,
        imageQuality: 80,
      );
      if (picked == null) return;
      final bytes = await picked.readAsBytes();
      if (!mounted) return;
      setState(() {
        _pendingImageBase64 = base64Encode(bytes);
        _imageGenMode = false;
      });
    } catch (e) {
      _showSnack('تعذر اختيار الصورة: $e');
    }
  }

  Future<void> _sendMessage([
    String? overridePrompt,
    bool? forceImageGen,
  ]) async {
    final text = (overridePrompt ?? _promptController.text).trim();
    final attachedImage = _pendingImageBase64;
    final generateImage = forceImageGen ?? _imageGenMode;

    if ((text.isEmpty && attachedImage == null) || _isLoading) return;

    final apiKey = _effectiveApiKey;
    if (apiKey.isEmpty) {
      _showSnack('يرجى إدخال مفتاح Gemini API من الإعدادات أولاً.');
      return;
    }

    if (overridePrompt == null) {
      _promptController.clear();
    }

    setState(() {
      _pendingImageBase64 = null;
      _messages.add(
        ChatMessage(
          role: 'user',
          text: generateImage ? '🎨 طلب رسم صورة: $text' : text,
          imageBase64: attachedImage,
          timestamp: DateTime.now(),
        ),
      );
      _isLoading = true;
      _loadingLabel = generateImage
          ? 'البراء يرسم الصورة من خيالك...'
          : 'البراء يحلل ويكتب الرد...';
    });
    _scrollToBottom();
    await _savePersistentState();

    if (generateImage) {
      await _generateImageWithImagen(text, apiKey);
      return;
    }

    try {
      final uri = Uri.parse(
        'https://generativelanguage.googleapis.com/v1beta/models/$_chatModel:generateContent?key=$apiKey',
      );

      final payload = {
        'systemInstruction': {
          'parts': [
            {'text': _systemInstruction()},
          ],
        },
        'generationConfig': {
          'temperature': 0.7,
          'topP': 0.95,
          'maxOutputTokens': _lengthMode == ResponseLengthMode.concise
              ? 450
              : (_lengthMode == ResponseLengthMode.balanced ? 1000 : 2048),
        },
        'contents': _buildConversationContents(
          text.isEmpty ? 'صف هذه الصورة وحلل محتواها.' : text,
          attachedImage,
        ),
      };

      final response = await http.post(
        uri,
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode(payload),
      );

      if (response.statusCode >= 200 && response.statusCode < 300) {
        final decoded = jsonDecode(response.body);
        final candidates = decoded['candidates'] ?? [];
        String replyText = 'لم أتمكن من استخراج نص من الرد.';

        if (candidates is List && candidates.isNotEmpty) {
          final parts = candidates.first['content']?['parts'] ?? [];
          if (parts is List) {
            final combined = parts
                .map((p) => p['text']?.toString() ?? '')
                .where((t) => t.isNotEmpty)
                .join('\n')
                .trim();
            if (combined.isNotEmpty) {
              replyText = combined;
            }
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
        await _savePersistentState();

        if (_autoSpeakReplies) {
          await _speakText(replyText);
        }
      } else {
        String errDetail = 'رمز الحالة: ${response.statusCode}';
        try {
          final errJson = jsonDecode(response.body);
          if (errJson['error']?['message'] != null) {
            errDetail = errJson['error']['message'].toString();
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
              text: 'حدث خطأ في الاتصال: $e',
              timestamp: DateTime.now(),
            ),
          );
        });
      }
    } finally {
      if (mounted) {
        setState(() => _isLoading = false);
      }
      _scrollToBottom();
    }
  }

  Future<void> _generateImageWithImagen(String prompt, String apiKey) async {
    try {
      final uri = Uri.parse(
        'https://generativelanguage.googleapis.com/v1beta/models/$_imageModel:predict?key=$apiKey',
      );

      final payload = {
        'instances': [
          {'prompt': prompt},
        ],
        'parameters': {
          'sampleCount': 1,
        },
      };

      final response = await http.post(
        uri,
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode(payload),
      );

      if (response.statusCode >= 200 && response.statusCode < 300) {
        final decoded = jsonDecode(response.body);
        final predictions = decoded['predictions'] ?? [];
        String? b64Image;

        if (predictions is List && predictions.isNotEmpty) {
          b64Image = predictions.first['bytesBase64Encoded']?.toString();
        }

        if (b64Image != null && b64Image.isNotEmpty) {
          if (mounted) {
            setState(() {
              _messages.add(
                ChatMessage(
                  role: 'assistant',
                  text: 'تم رسم الصورة بناءً على وصفك:',
                  imageBase64: b64Image,
                  isGeneratedImage: true,
                  timestamp: DateTime.now(),
                ),
              );
            });
          }
          await _savePersistentState();
        } else {
          if (mounted) {
            setState(() {
              _messages.add(
                ChatMessage(
                  role: 'assistant',
                  text: 'لم يتم إرجاع صورة من الخادم. جرب وصفاً آخر أوضح.',
                  timestamp: DateTime.now(),
                ),
              );
            });
          }
        }
      } else {
        String errDetail = 'رمز الحالة: ${response.statusCode}';
        try {
          final errJson = jsonDecode(response.body);
          if (errJson['error']?['message'] != null) {
            errDetail = errJson['error']['message'].toString();
          }
        } catch (_) {}

        if (mounted) {
          setState(() {
            _messages.add(
              ChatMessage(
                role: 'assistant',
                text: 'تعذر توليد الصورة: $errDetail',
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
              text: 'حدث خطأ أثناء توليد الصورة: $e',
              timestamp: DateTime.now(),
            ),
          );
        });
      }
    } finally {
      if (mounted) {
        setState(() => _isLoading = false);
      }
      _scrollToBottom();
    }
  }

  Future<void> _toggleListening() async {
    if (_isListening) {
      await _speechToText.stop();
      setState(() => _isListening = false);
      return;
    }

    if (!_speechAvailable) {
      final ok = await _speechToText.initialize();
      setState(() => _speechAvailable = ok);
      if (!ok) {
        _showSnack('خدمة التعرف على الصوت غير متاحة على هذا الجهاز.');
        return;
      }
    }

    setState(() => _isListening = true);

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
    final clean = text.replaceAll('*', '').trim();
    if (clean.isEmpty) return;

    if (_isSpeaking) {
      await _flutterTts.stop();
      setState(() => _isSpeaking = false);
      return;
    }

    setState(() => _isSpeaking = true);
    await _flutterTts.speak(clean);
  }

  Future<void> _clearSessionMemory() async {
    setState(() {
      _messages.clear();
      _messages.add(
        ChatMessage(
          role: 'assistant',
          text: 'تم بدء محادثة جديدة مع الحفاظ على مفتاحك ومهامك.',
          timestamp: DateTime.now(),
        ),
      );
    });
    await _savePersistentState();
  }

  Future<void> _addTask() async {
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
    await _savePersistentState();
  }

  void _openTasksSheet() {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: const Color(0xFF0F172A),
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
                    'إدارة المهام اليومية المحفوظة',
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
                          onSubmitted: (_) async {
                            await _addTask();
                            setModalState(() {});
                          },
                        ),
                      ),
                      const SizedBox(width: 8),
                      FilledButton(
                        onPressed: () async {
                          await _addTask();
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
                            onPressed: () async {
                              setState(() => _tasks.removeAt(index));
                              setModalState(() {});
                              await _savePersistentState();
                            },
                          ),
                          onChanged: (val) async {
                            setState(() => task.completed = val ?? false);
                            setModalState(() {});
                            await _savePersistentState();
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
      backgroundColor: const Color(0xFF0F172A),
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
                      labelText: 'مفتاح Gemini API (يُحفظ تلقائياً)',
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
                      setState(() => _localeId = val);
                      setModalState(() {});
                    },
                  ),
                  const SizedBox(height: 8),
                  SwitchListTile(
                    title: const Text('نطق الردود تلقائياً'),
                    value: _autoSpeakReplies,
                    onChanged: (val) {
                      setState(() => _autoSpeakReplies = val);
                      setModalState(() {});
                    },
                  ),
                  const SizedBox(height: 8),
                  FilledButton(
                    onPressed: () async {
                      await _savePersistentState();
                      if (!ctx.mounted) return;
                      setState(() {});
                      Navigator.of(ctx).pop();
                      _showSnack('تم حفظ الإعدادات والمفتاح على جهازك.');
                    },
                    child: const Text('حفظ دائم'),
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
          _scrollController.position.maxScrollExtent + 160,
          duration: const Duration(milliseconds: 280),
          curve: Curves.easeOut,
        );
      }
    });
  }

  Uint8List? _decodeBase64Safe(String? data) {
    if (data == null || data.isEmpty) return null;
    try {
      return base64Decode(data);
    } catch (_) {
      return null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final openTasksCount = _tasks.where((t) => !t.completed).length;

    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        body: Container(
          decoration: const BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topRight,
              end: Alignment.bottomLeft,
              colors: [
                Color(0xFF061326),
                Color(0xFF0A1D37),
                Color(0xFF050A14),
              ],
            ),
          ),
          child: SafeArea(
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 8, 16, 6),
                  child: Row(
                    children: [
                      Container(
                        width: 40,
                        height: 40,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          gradient: const LinearGradient(
                            colors: [Color(0xFF00E5FF), Color(0xFF3B82F6)],
                          ),
                          boxShadow: [
                            BoxShadow(
                              color: const Color(0xFF00E5FF).withOpacity(0.35),
                              blurRadius: 12,
                            ),
                          ],
                        ),
                        child: const Icon(
                          Icons.auto_awesome,
                          color: Color(0xFF050A14),
                        ),
                      ),
                      const SizedBox(width: 10),
                      const Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'البراء | Baraa AI',
                              style: TextStyle(
                                fontSize: 18,
                                fontWeight: FontWeight.bold,
                                color: Colors.white,
                              ),
                            ),
                            Text(
                              'ذكاء اصطناعي متكامل • نصوص وصور وصوت',
                              style: TextStyle(
                                fontSize: 11,
                                color: Color(0xFF94A3B8),
                              ),
                            ),
                          ],
                        ),
                      ),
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
                        tooltip: 'محادثة جديدة',
                        onPressed: _clearSessionMemory,
                        icon: const Icon(Icons.refresh_rounded),
                      ),
                      IconButton(
                        tooltip: 'الإعدادات',
                        onPressed: _openSettingsSheet,
                        icon: const Icon(Icons.tune_rounded),
                      ),
                    ],
                  ),
                ),
                if (_effectiveApiKey.isEmpty)
                  Container(
                    margin: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 4,
                    ),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 8,
                    ),
                    decoration: BoxDecoration(
                      color: const Color(0xFF1E293B).withOpacity(0.9),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color: const Color(0xFF00E5FF).withOpacity(0.4),
                      ),
                    ),
                    child: Row(
                      children: [
                        const Expanded(
                          child: Text(
                            'أدخل مفتاح Gemini API مرة واحدة وسيُحفظ تلقائياً.',
                            style: TextStyle(fontSize: 12),
                          ),
                        ),
                        TextButton(
                          onPressed: _openSettingsSheet,
                          child: const Text('ضبط المفتاح'),
                        ),
                      ],
                    ),
                  ),
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 4,
                  ),
                  child: Row(
                    children: [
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
                  height: 78,
                  child: ListView.separated(
                    scrollDirection: Axis.horizontal,
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    itemCount: _sceneTemplates.length,
                    separatorBuilder: (_, __) => const SizedBox(width: 8),
                    itemBuilder: (context, index) {
                      final tpl = _sceneTemplates[index];
                      final isImg = tpl['isImage'] == 'true';
                      return SizedBox(
                        width: 175,
                        child: InkWell(
                          borderRadius: BorderRadius.circular(16),
                          onTap: () {
                            final prompt = tpl['prompt'] ?? '';
                            if (prompt.endsWith(': ')) {
                              _promptController.text = prompt;
                              _promptController.selection =
                                  TextSelection.fromPosition(
                                TextPosition(offset: prompt.length),
                              );
                            } else {
                              _sendMessage(prompt, isImg);
                            }
                          },
                          child: Container(
                            padding: const EdgeInsets.all(10),
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(16),
                              color: Colors.white.withOpacity(0.06),
                              border: Border.all(
                                color: isImg
                                    ? const Color(0xFF00E5FF).withOpacity(0.5)
                                    : Colors.white.withOpacity(0.12),
                              ),
                            ),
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
                                    fontSize: 13,
                                    color: Colors.white,
                                  ),
                                ),
                                const SizedBox(height: 3),
                                Text(
                                  tpl['subtitle'] ?? '',
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontSize: 11,
                                    color: Color(0xFF94A3B8),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      );
                    },
                  ),
                ),
                const SizedBox(height: 6),
                Expanded(
                  child: ListView.builder(
                    controller: _scrollController,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 6,
                    ),
                    itemCount: _messages.length + (_isLoading ? 1 : 0),
                    itemBuilder: (context, index) {
                      if (index == _messages.length) {
                        return Align(
                          alignment: Alignment.centerRight,
                          child: Container(
                            margin: const EdgeInsets.symmetric(vertical: 6),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 14,
                              vertical: 10,
                            ),
                            decoration: BoxDecoration(
                              color: Colors.white.withOpacity(0.07),
                              borderRadius: BorderRadius.circular(16),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                const SizedBox(
                                  width: 16,
                                  height: 16,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: Color(0xFF00E5FF),
                                  ),
                                ),
                                const SizedBox(width: 10),
                                Text(
                                  _loadingLabel,
                                  style: const TextStyle(fontSize: 13),
                                ),
                              ],
                            ),
                          ),
                        );
                      }

                      final msg = _messages[index];
                      final isUser = msg.role == 'user';
                      final imgBytes = _decodeBase64Safe(msg.imageBase64);

                      return Align(
                        alignment: isUser
                            ? Alignment.centerLeft
                            : Alignment.centerRight,
                        child: Container(
                          constraints: BoxConstraints(
                            maxWidth: MediaQuery.of(context).size.width * 0.84,
                          ),
                          margin: const EdgeInsets.symmetric(vertical: 6),
                          padding: const EdgeInsets.all(13),
                          decoration: BoxDecoration(
                            gradient: isUser
                                ? const LinearGradient(
                                    colors: [
                                      Color(0xFF0284C7),
                                      Color(0xFF0369A1),
                                    ],
                                  )
                                : null,
                            color: isUser
                                ? null
                                : Colors.white.withOpacity(0.08),
                            borderRadius: BorderRadius.circular(18),
                            border: Border.all(
                              color: isUser
                                  ? const Color(0xFF38BDF8).withOpacity(0.4)
                                  : Colors.white.withOpacity(0.1),
                            ),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              if (msg.text.isNotEmpty)
                                SelectableText(
                                  msg.text,
                                  style: const TextStyle(
                                    fontSize: 14.5,
                                    height: 1.45,
                                    color: Colors.white,
                                  ),
                                ),
                              if (imgBytes != null) ...[
                                const SizedBox(height: 8),
                                ClipRRect(
                                  borderRadius: BorderRadius.circular(12),
                                  child: Image.memory(
                                    imgBytes,
                                    fit: BoxFit.cover,
                                  ),
                                ),
                              ],
                              if (!isUser)
                                Row(
                                  mainAxisAlignment: MainAxisAlignment.end,
                                  children: [
                                    IconButton(
                                      visualDensity: VisualDensity.compact,
                                      tooltip: 'نسخ النص',
                                      onPressed: () {
                                        Clipboard.setData(
                                          ClipboardData(text: msg.text),
                                        );
                                        _showSnack('تم نسخ الرد');
                                      },
                                      icon: const Icon(
                                        Icons.copy_rounded,
                                        size: 17,
                                        color: Color(0xFF94A3B8),
                                      ),
                                    ),
                                    IconButton(
                                      visualDensity: VisualDensity.compact,
                                      tooltip: 'قراءة صوتية',
                                      onPressed: () => _speakText(msg.text),
                                      icon: Icon(
                                        _isSpeaking
                                            ? Icons.stop_circle_outlined
                                            : Icons.volume_up_outlined,
                                        size: 19,
                                        color: const Color(0xFF00E5FF),
                                      ),
                                    ),
                                  ],
                                ),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
                ),
                if (_pendingImageBase64 != null)
                  Container(
                    margin: const EdgeInsets.fromLTRB(12, 4, 12, 0),
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: Colors.white.withOpacity(0.08),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Row(
                      children: [
                        ClipRRect(
                          borderRadius: BorderRadius.circular(8),
                          child: Image.memory(
                            base64Decode(_pendingImageBase64!),
                            width: 48,
                            height: 48,
                            fit: BoxFit.cover,
                          ),
                        ),
                        const SizedBox(width: 10),
                        const Expanded(
                          child: Text(
                            'صورة مرفقة جاهزة للإرسال',
                            style: TextStyle(fontSize: 12),
                          ),
                        ),
                        IconButton(
                          icon: const Icon(Icons.close),
                          onPressed: () =>
                              setState(() => _pendingImageBase64 = null),
                        ),
                      ],
                    ),
                  ),
                Container(
                  padding: const EdgeInsets.fromLTRB(10, 8, 10, 10),
                  decoration: BoxDecoration(
                    color: const Color(0xFF091224).withOpacity(0.95),
                    border: Border(
                      top: BorderSide(color: Colors.white.withOpacity(0.08)),
                    ),
                  ),
                  child: Row(
                    children: [
                      IconButton(
                        tooltip: 'إرفاق صورة لتحليلها',
                        onPressed: () => _pickImage(ImageSource.gallery),
                        icon: const Icon(
                          Icons.add_photo_alternate_outlined,
                          color: Color(0xFF38BDF8),
                        ),
                      ),
                      IconButton(
                        tooltip: _imageGenMode
                            ? 'وضع رسم الصور مفعّل'
                            : 'تفعيل رسم الصور',
                        onPressed: () {
                          setState(() {
                            _imageGenMode = !_imageGenMode;
                            if (_imageGenMode) _pendingImageBase64 = null;
                          });
                        },
                        icon: Icon(
                          Icons.palette_outlined,
                          color: _imageGenMode
                              ? const Color(0xFF00E5FF)
                              : const Color(0xFF94A3B8),
                        ),
                      ),
                      IconButton(
                        tooltip: 'تحدث صوتياً',
                        onPressed: _toggleListening,
                        icon: Icon(
                          _isListening ? Icons.mic_off : Icons.mic_none_rounded,
                          color: _isListening
                              ? Colors.redAccent
                              : const Color(0xFF94A3B8),
                        ),
                      ),
                      Expanded(
                        child: TextField(
                          controller: _promptController,
                          minLines: 1,
                          maxLines: 4,
                          decoration: InputDecoration(
                            hintText: _imageGenMode
                                ? 'اكتب وصف الصورة التي تريد رسمها...'
                                : 'اسأل البراء أو اكتب بأي لهجة...',
                            filled: true,
                            fillColor: Colors.white.withOpacity(0.07),
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(22),
                              borderSide: BorderSide.none,
                            ),
                            contentPadding: const EdgeInsets.symmetric(
                              horizontal: 14,
                              vertical: 10,
                            ),
                          ),
                          onSubmitted: (_) => _sendMessage(),
                        ),
                      ),
                      const SizedBox(width: 6),
                      Container(
                        decoration: const BoxDecoration(
                          shape: BoxShape.circle,
                          gradient: LinearGradient(
                            colors: [Color(0xFF00E5FF), Color(0xFF0284C7)],
                          ),
                        ),
                        child: IconButton(
                          tooltip: 'إرسال',
                          onPressed: _isLoading ? null : () => _sendMessage(),
                          icon: const Icon(
                            Icons.send_rounded,
                            color: Color(0xFF050A14),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
