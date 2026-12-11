import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_tts/flutter_tts.dart';
import 'package:http/http.dart' as http;
import 'package:speech_to_text/speech_to_text.dart' as stt;

const String _envGeminiApiKey = String.fromEnvironment('GEMINI_API_KEY');
const String _geminiModel = 'gemini-3.5-flash-lite';

String _runtimeApiKey = '';

String getActiveGeminiApiKey() {
  if (_runtimeApiKey.trim().isNotEmpty) {
    return _runtimeApiKey.trim();
  }
  return _envGeminiApiKey.trim();
}

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const BaraaAssistantApp());
}

class BaraaAssistantApp extends StatelessWidget {
  const BaraaAssistantApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'براء | Baraa AI',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        useMaterial3: true,
        colorSchemeSeed: const Color(0xFF0E7C66),
        brightness: Brightness.dark,
        fontFamily: 'Roboto',
      ),
      home: const Directionality(
        textDirection: TextDirection.rtl,
        child: BaraaHomeScreen(),
      ),
    );
  }
}

class ChatMessageItem {
  final String text;
  final bool isUser;
  final DateTime timestamp;
  final String? modeTag;

  ChatMessageItem({
    required this.text,
    required this.isUser,
    required this.timestamp,
    this.modeTag,
  });

  Map<String, dynamic> toJson() => {
        'text': text,
        'isUser': isUser,
        'timestamp': timestamp.toIso8601String(),
        'modeTag': modeTag,
      };

  factory ChatMessageItem.fromJson(Map<String, dynamic> json) {
    return ChatMessageItem(
      text: (json['text'] ?? '').toString(),
      isUser: json['isUser'] == true,
      timestamp: DateTime.tryParse((json['timestamp'] ?? '').toString()) ??
          DateTime.now(),
      modeTag: json['modeTag']?.toString(),
    );
  }
}

class ChatSession {
  final String id;
  String title;
  DateTime updatedAt;
  List<ChatMessageItem> messages;

  ChatSession({
    required this.id,
    required this.title,
    required this.updatedAt,
    required this.messages,
  });

  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'updatedAt': updatedAt.toIso8601String(),
        'messages': messages.map((m) => m.toJson()).toList(),
      };

  factory ChatSession.fromJson(Map<String, dynamic> json) {
    final rawMsgs = (json['messages'] as List?) ?? [];
    return ChatSession(
      id: (json['id'] ?? DateTime.now().millisecondsSinceEpoch.toString())
          .toString(),
      title: (json['title'] ?? 'محادثة جديدة').toString(),
      updatedAt: DateTime.tryParse((json['updatedAt'] ?? '').toString()) ??
          DateTime.now(),
      messages: rawMsgs
          .whereType()
          .map((e) => ChatMessageItem.fromJson(Map<String, dynamic>.from(e)))
          .toList(),
    );
  }
}

class DailyTaskItem {
  final String id;
  final String title;
  bool isDone;

  DailyTaskItem({
    required this.id,
    required this.title,
    this.isDone = false,
  });

  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'isDone': isDone,
      };

  factory DailyTaskItem.fromJson(Map<String, dynamic> json) {
    return DailyTaskItem(
      id: (json['id'] ?? '').toString(),
      title: (json['title'] ?? '').toString(),
      isDone: json['isDone'] == true,
    );
  }
}

enum BaraaFaceMood {
  idle,
  listening,
  thinking,
  speaking,
  happy,
}

class BaraaHomeScreen extends StatefulWidget {
  const BaraaHomeScreen({super.key});

  @override
  State<BaraaHomeScreen> createState() => _BaraaHomeScreenState();
}

class _BaraaHomeScreenState extends State<BaraaHomeScreen>
    with SingleTickerProviderStateMixin {
  final TextEditingController _textController = TextEditingController();
  final ScrollController _scrollController = ScrollController();

  late final AnimationController _faceController;
  final FlutterTts _flutterTts = FlutterTts();
  final stt.SpeechToText _speech = stt.SpeechToText();

  List<ChatSession> _sessions = [];
  String _activeSessionId = '';
  List<DailyTaskItem> _tasks = [];

  String _selectedMode = 'محادثة يمنية';
  String _replyLength = 'متوسط';
  bool _autoSpeak = false;
  bool _isSpeaking = false;
  bool _isListening = false;
  bool _speechAvailable = false;
  bool _isLoading = false;
  BaraaFaceMood _faceMood = BaraaFaceMood.idle;

  final List<String> _modes = [
    'محادثة يمنية',
    'توليد فكرة صورة/فيديو',
    'مساعد يومي',
  ];

  final List<String> _lengths = ['مختصر', 'متوسط', 'مفصل'];

  final List> _sceneTemplates = [
    {
      'label': 'سينمائي يمني',
      'prompt':
          'صمم فكرة مشهد فيديو سينمائي في صنعاء القديمة وقت الغروب مع إضاءة ذهبية دافئة، واكتب في النهاية برومبت إنجليزي احترافي بين علامتي ```.',
    },
    {
      'label': 'طبيعة وضباب',
      'prompt':
          'صمم فكرة صورة فائقة الواقعية لجبال إب الخضراء وسط الضباب بعد المطر مع حركة كاميرا بطيئة، واكتب في النهاية برومبت إنجليزي احترافي بين علامتي ```.',
    },
    {
      'label': 'إعلان منتج',
      'prompt':
          'صمم فكرة إعلان بصري احترافي للبن اليمني الفاخر بأسلوب استوديو حديث وإضاءة درامية، واكتب في النهاية برومبت إنجليزي احترافي بين علامتي ```.',
    },
  ];

  ChatSession get _currentSession {
    if (_sessions.isEmpty) {
      final initial = _createWelcomeSession();
      _sessions = [initial];
      _activeSessionId = initial.id;
      return initial;
    }
    return _sessions.firstWhere(
      (s) => s.id == _activeSessionId,
      orElse: () => _sessions.first,
    );
  }

  List<ChatMessageItem> get _messages => _currentSession.messages;

  @override
  void initState() {
    super.initState();
    _faceController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1200),
    )..repeat(reverse: true);

    _sessions = [_createWelcomeSession()];
    _activeSessionId = _sessions.first.id;

    _initVoiceServices();
    _loadAllLocalData();
  }

  ChatSession _createWelcomeSession() {
    final id = DateTime.now().millisecondsSinceEpoch.toString();
    return ChatSession(
      id: id,
      title: 'محادثة جديدة',
      updatedAt: DateTime.now(),
      messages: [
        ChatMessageItem(
          text:
              'يا هلا والله ومسهلا! أنا براء بحلتي الجديدة: أتذكر سياق كلامنا، أسمعك بالمايك، وأقرأ لك الردود بصوتي. اضغط أيقونة المفتاح (🔑) بالأعلى إذا ما قد أضفت مفتاحك.',
          isUser: false,
          timestamp: DateTime.now(),
          modeTag: 'ترحيب',
        ),
      ],
    );
  }

  Future<void> _initVoiceServices() async {
    try {
      await _flutterTts.setLanguage('ar');
      await _flutterTts.setSpeechRate(0.48);
      await _flutterTts.setPitch(1.0);
      _flutterTts.setStartHandler(() {
        if (mounted) {
          setState(() {
            _isSpeaking = true;
            _faceMood = BaraaFaceMood.speaking;
          });
        }
      });
      _flutterTts.setCompletionHandler(() {
        if (mounted) {
          setState(() {
            _isSpeaking = false;
            if (!_isLoading && !_isListening) {
              _faceMood = BaraaFaceMood.idle;
            }
          });
        }
      });
      _flutterTts.setCancelHandler(() {
        if (mounted) {
          setState(() {
            _isSpeaking = false;
            if (!_isLoading && !_isListening) {
              _faceMood = BaraaFaceMood.idle;
            }
          });
        }
      });
    } catch (_) {}

    try {
      _speechAvailable = await _speech.initialize(
        onStatus: (status) {
          if ((status == 'done' || status == 'notListening') && mounted) {
            setState(() {
              _isListening = false;
              if (!_isLoading && !_isSpeaking) {
                _faceMood = BaraaFaceMood.idle;
              }
            });
          }
        },
        onError: (_) {
          if (mounted) {
            setState(() {
              _isListening = false;
              if (!_isLoading && !_isSpeaking) {
                _faceMood = BaraaFaceMood.idle;
              }
            });
          }
        },
      );
    } catch (_) {
      _speechAvailable = false;
    }
  }

  Directory _getAppStorageDir() {
    final sep = Platform.pathSeparator;
    final dir = Directory('${Directory.systemTemp.path}${sep}baraa_ai_data');
    if (!dir.existsSync()) {
      dir.createSync(recursive: true);
    }
    return dir;
  }

  File _getLocalKeyFile() {
    final sep = Platform.pathSeparator;
    return File('${_getAppStorageDir().path}${sep}baraa_local_key.txt');
  }

  File _getSessionsFile() {
    final sep = Platform.pathSeparator;
    return File('${_getAppStorageDir().path}${sep}baraa_sessions.json');
  }

  File _getTasksFile() {
    final sep = Platform.pathSeparator;
    return File('${_getAppStorageDir().path}${sep}baraa_tasks.json');
  }

  File _getPrefsFile() {
    final sep = Platform.pathSeparator;
    return File('${_getAppStorageDir().path}${sep}baraa_prefs.json');
  }

  Future<void> _loadAllLocalData() async {
    try {
      final keyFile = _getLocalKeyFile();
      if (await keyFile.exists()) {
        final saved = (await keyFile.readAsString()).trim();
        if (saved.isNotEmpty) {
          _runtimeApiKey = saved;
        }
      } else {
        final legacyFile = File(
            '${Directory.systemTemp.path}${Platform.pathSeparator}baraa_local_key.txt');
        if (await legacyFile.exists()) {
          final legacyKey = (await legacyFile.readAsString()).trim();
          if (legacyKey.isNotEmpty) {
            _runtimeApiKey = legacyKey;
            await keyFile.writeAsString(legacyKey, flush: true);
          }
        }
      }
    } catch (_) {}

    try {
      final prefsFile = _getPrefsFile();
      if (await prefsFile.exists()) {
        final data = jsonDecode(await prefsFile.readAsString());
        if (data is Map) {
          _autoSpeak = data['autoSpeak'] == true;
          final len = data['replyLength']?.toString();
          if (len != null && _lengths.contains(len)) {
            _replyLength = len;
          }
        }
      }
    } catch (_) {}

    try {
      final sessionsFile = _getSessionsFile();
      if (await sessionsFile.exists()) {
        final decoded = jsonDecode(await sessionsFile.readAsString());
        if (decoded is List && decoded.isNotEmpty) {
          final loaded = decoded
              .whereType()
              .map((e) => ChatSession.fromJson(Map<String, dynamic>.from(e)))
              .toList();
          if (loaded.isNotEmpty) {
            _sessions = loaded;
            _activeSessionId = loaded.first.id;
          }
        }
      }
    } catch (_) {}

    try {
      final tasksFile = _getTasksFile();
      if (await tasksFile.exists()) {
        final decoded = jsonDecode(await tasksFile.readAsString());
        if (decoded is List) {
          _tasks = decoded
              .whereType()
              .map((e) => DailyTaskItem.fromJson(Map<String, dynamic>.from(e)))
              .toList();
        }
      }
    } catch (_) {}

    if (mounted) setState(() {});
  }

  Future<void> _persistSessions() async {
    try {
      final file = _getSessionsFile();
      final encoded = jsonEncode(_sessions.map((s) => s.toJson()).toList());
      await file.writeAsString(encoded, flush: true);
    } catch (_) {}
  }

  Future<void> _persistTasks() async {
    try {
      final file = _getTasksFile();
      final encoded = jsonEncode(_tasks.map((t) => t.toJson()).toList());
      await file.writeAsString(encoded, flush: true);
    } catch (_) {}
  }

  Future<void> _persistPrefs() async {
    try {
      final file = _getPrefsFile();
      await file.writeAsString(
        jsonEncode({
          'autoSpeak': _autoSpeak,
          'replyLength': _replyLength,
        }),
        flush: true,
      );
    } catch (_) {}
  }

  Future<void> _saveKeyToDevice(String key) async {
    final cleanKey = key.trim();
    setState(() {
      _runtimeApiKey = cleanKey;
    });
    try {
      final file = _getLocalKeyFile();
      if (cleanKey.isEmpty) {
        if (await file.exists()) {
          await file.delete();
        }
      } else {
        await file.writeAsString(cleanKey, flush: true);
      }
    } catch (_) {}
  }

  @override
  void dispose() {
    _flutterTts.stop();
    _speech.stop();
    _faceController.dispose();
    _textController.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  String _buildSystemPrompt() {
    String lengthRule;
    switch (_replyLength) {
      case 'مختصر':
        lengthRule = 'اجعل إجابتك مختصرة ومباشرة في سطرين أو ثلاث نقاط مركزة.';
        break;
      case 'مفصل':
        lengthRule = 'اشرح بتفصيل واضح ومنظم مع أمثلة عملية عند الحاجة.';
        break;
      case 'متوسط':
      default:
        lengthRule = 'اجعل إجابتك متوازنة وواضحة بدون إطالة مملة ولا اختصار مخل.';
        break;
    }

    switch (_selectedMode) {
      case 'توليد فكرة صورة/فيديو':
        return 'أنت "براء"، مخرج إبداعي باللهجة اليمنية. عند طلب فكرة صورة أو مشهد فيديو، اكتب وصفاً بصرياً واضحاً (المشهد، الإضاءة، الزاوية، الحركة، والأسلوب) باللهجة اليمنية، ثم أضف في نهاية ردك برومبت إنجليزي احترافي جاهز للنسخ محصوراً بين علامتي ``` (كود بلوك). $lengthRule';
      case 'مساعد يومي':
        return 'أنت "براء"، مساعد عملي منظم باللهجة اليمنية. ساعد المستخدم في ترتيب مهامه، يومه، رسائله، أو قراراته السريعة بأسلوب عملي وخطوات واضحة. $lengthRule';
      case 'محادثة يمنية':
      default:
        return 'أنت "براء" (Baraa)، مساعد ذكي يمني ودود ولبق. تحدّث بلهجة يمنية طبيعية ومفهومة للجميع (مثل: يا هلا، تمام، أبشر، إن شاء الله، تمام التمام)، وتذكر سياق المحادثة السابقة بدقة. $lengthRule';
    }
  }

  Future<void> _speakText(String rawText) async {
    final cleanText = rawText
        .replaceAll(RegExp(r'```[\s\S]*?```'), '')
        .replaceAll(RegExp(r'[*#`_]'), '')
        .trim();
    if (cleanText.isEmpty) return;

    try {
      if (_isSpeaking) {
        await _flutterTts.stop();
        return;
      }
      await _flutterTts.speak(cleanText);
    } catch (_) {}
  }

  Future<void> _toggleListening() async {
    if (_isListening) {
      await _speech.stop();
      setState(() {
        _isListening = false;
        _faceMood = BaraaFaceMood.idle;
      });
      return;
    }

    if (!_speechAvailable) {
      _speechAvailable = await _speech.initialize();
    }

    if (!_speechAvailable) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('تعذر تشغيل الميكروفون؛ تأكد من منح إذن الصوت للتطبيق.'),
        ),
      );
      return;
    }

    await _flutterTts.stop();
    setState(() {
      _isListening = true;
      _faceMood = BaraaFaceMood.listening;
    });

    await _speech.listen(
      localeId: 'ar_SA',
      listenMode: stt.ListenMode.dictation,
      onResult: (result) {
        if (!mounted) return;
        setState(() {
          _textController.text = result.recognizedWords;
          _textController.selection = TextSelection.fromPosition(
            TextPosition(offset: _textController.text.length),
          );
        });
      },
    );
  }

  String? _extractEnglishPrompt(String text) {
    final codeMatch = RegExp(r'```(?:text|prompt)?\s*([\s\S]*?)```').firstMatch(text);
    if (codeMatch != null) {
      final extracted = codeMatch.group(1)?.trim() ?? '';
      if (extracted.isNotEmpty) return extracted;
    }
    return null;
  }

  Future<void> _copyMessageText(
    String text, {
    String notice = 'تم نسخ النص إلى الحافظة.',
  }) async {
    await Clipboard.setData(ClipboardData(text: text));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(notice),
        duration: const Duration(seconds: 2),
      ),
    );
  }

  List> _buildConversationContents(String latestUserPrompt) {
    final history = _messages.where((m) => m.modeTag != 'ترحيب').toList();
    final recent = history.length > 10
        ? history.sublist(history.length - 10)
        : history;

    final contents = >[];
    for (final item in recent) {
      contents.add({
        'role': item.isUser ? 'user' : 'model',
        'parts': [
          {'text': item.text}
        ],
      });
    }

    if (contents.isEmpty ||
        contents.last['role'] != 'user' ||
        (contents.last['parts'] as List).first['text'] != latestUserPrompt) {
      contents.add({
        'role': 'user',
        'parts': [
          {'text': latestUserPrompt}
        ],
      });
    }

    return contents;
  }

  Future<String> _callGeminiApi({
    required String prompt,
    required String systemInstruction,
  }) async {
    final apiKey = getActiveGeminiApiKey();
    if (apiKey.isEmpty) {
      return 'مفتاح GEMINI_API_KEY غير مضبوط حالياً.\n\nاضغط على أيقونة المفتاح (🔑) في الشريط العلوي والصق مفتاحك لتفعيل الردود الحقيقية فوراً.';
    }

    final uri = Uri.parse(
      'https://generativelanguage.googleapis.com/v1beta/models/$_geminiModel:generateContent',
    );

    final payload = {
      'contents': _buildConversationContents(prompt),
      'systemInstruction': {
        'parts': [
          {'text': systemInstruction}
        ],
      },
    };

    try {
      final response = await http
          .post(
            uri,
            headers: {
              'Content-Type': 'application/json',
              'x-goog-api-key': apiKey,
            },
            body: jsonEncode(payload),
          )
          .timeout(const Duration(seconds: 35));

      if (response.statusCode >= 200 && response.statusCode < 300) {
        final decoded = jsonDecode(response.body);
        if (decoded is Map) {
          final candidates = decoded['candidates'] as List?;
          if (candidates != null && candidates.isNotEmpty) {
            final first = candidates.first;
            final content = first is Map ? first['content'] as Map? : null;
            final resParts = content?['parts'] as List?;
            if (resParts != null && resParts.isNotEmpty) {
              final firstPart = resParts.first;
              final reply =
                  firstPart is Map ? firstPart['text'] as String? : null;
              if (reply != null && reply.trim().isNotEmpty) {
                return reply.trim();
              }
            }
          }
        }
        return 'وصل رد (HTTP ${response.statusCode}) لكن بنية البيانات غير متوقعة:\n${response.body}';
      } else {
        return 'فشل الطلب برمز HTTP ${response.statusCode}.\nتفاصيل الاستجابة:\n${response.body}';
      }
    } on TimeoutException catch (e) {
      return 'انتهت مهلة الاتصال (Timeout).\nالتفاصيل: $e';
    } on SocketException catch (e) {
      return 'خطأ شبكة أو اتصال (SocketException).\nالتفاصيل: ${e.message}';
    } on FormatException catch (e) {
      return 'خطأ في قراءة/تحليل البيانات (FormatException).\nالتفاصيل: ${e.message}';
    } catch (e) {
      return 'فشل الاتصال بسبب استثناء:\n${e.runtimeType}: $e';
    }
  }

  Future<void> _sendMessage({String? customText}) async {
    if (_isLoading) return;

    final rawText = (customText ?? _textController.text).trim();
    if (rawText.isEmpty) return;

    if (_isListening) {
      await _speech.stop();
      _isListening = false;
    }

    final session = _currentSession;
    if (session.title == 'محادثة جديدة') {
      session.title =
          rawText.length > 26 ? '${rawText.substring(0, 26)}...' : rawText;
    }

    setState(() {
      session.messages.add(
        ChatMessageItem(
          text: rawText,
          isUser: true,
          timestamp: DateTime.now(),
          modeTag: _selectedMode,
        ),
      );
      session.updatedAt = DateTime.now();
      _textController.clear();
      _isLoading = true;
      _faceMood = BaraaFaceMood.thinking;
    });

    await _persistSessions();
    _scrollToBottom();

    final replyText = await _callGeminiApi(
      prompt: rawText,
      systemInstruction: _buildSystemPrompt(),
    );

    if (!mounted) return;

    setState(() {
      session.messages.add(
        ChatMessageItem(
          text: replyText,
          isUser: false,
          timestamp: DateTime.now(),
          modeTag: _selectedMode,
        ),
      );
      session.updatedAt = DateTime.now();
      _isLoading = false;
      _faceMood = BaraaFaceMood.happy;
    });

    await _persistSessions();
    _scrollToBottom();

    if (_autoSpeak) {
      await _speakText(replyText);
    } else {
      await Future<void>.delayed(const Duration(seconds: 2));
      if (mounted && !_isLoading && !_isSpeaking) {
        setState(() => _faceMood = BaraaFaceMood.idle);
      }
    }
  }

  void _scrollToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scrollController.hasClients) {
        _scrollController.animateTo(
          _scrollController.position.maxScrollExtent + 180,
          duration: const Duration(milliseconds: 300),
          curve: Curves.easeOut,
        );
      }
    });
  }

  void _startNewSession() {
    final fresh = _createWelcomeSession();
    setState(() {
      _sessions.insert(0, fresh);
      _activeSessionId = fresh.id;
    });
    _persistSessions();
  }

  void _showSessionsSheet() {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: const Color(0xFF15221F),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) {
        return Directionality(
          textDirection: TextDirection.rtl,
          child: StatefulBuilder(
            builder: (context, setModalState) {
              return Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        const Text(
                          'سجل المحادثات المحفوظة',
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        FilledButton.icon(
                          onPressed: () {
                            Navigator.pop(ctx);
                            _startNewSession();
                          },
                          icon: const Icon(Icons.add, size: 18),
                          label: const Text('محادثة جديدة'),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Flexible(
                      child: ListView.builder(
                        shrinkWrap: true,
                        itemCount: _sessions.length,
                        itemBuilder: (context, index) {
                          final item = _sessions[index];
                          final isSelected = item.id == _activeSessionId;
                          return ListTile(
                            selected: isSelected,
                            selectedTileColor: const Color(0xFF1F3832),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(12),
                            ),
                            leading: Icon(
                              isSelected
                                  ? Icons.chat_bubble_rounded
                                  : Icons.chat_bubble_outline_rounded,
                              color: const Color(0xFF4FD1B5),
                            ),
                            title: Text(
                              item.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            subtitle: Text(
                              '${item.messages.length} رسائل',
                              style: const TextStyle(fontSize: 12),
                            ),
                            trailing: _sessions.length > 1
                                ? IconButton(
                                    icon: const Icon(Icons.delete_outline,
                                        size: 20),
                                    onPressed: () {
                                      setState(() {
                                        _sessions.removeAt(index);
                                        if (_activeSessionId == item.id) {
                                          _activeSessionId =
                                              _sessions.first.id;
                                        }
                                      });
                                      setModalState(() {});
                                      _persistSessions();
                                    },
                                  )
                                : null,
                            onTap: () {
                              setState(() {
                                _activeSessionId = item.id;
                              });
                              Navigator.pop(ctx);
                            },
                          );
                        },
                      ),
                    ),
                  ],
                ),
              );
            },
          ),
        );
      },
    );
  }

  void _showTasksSheet() {
    final taskInput = TextEditingController();
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: const Color(0xFF15221F),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) {
        return Directionality(
          textDirection: TextDirection.rtl,
          child: StatefulBuilder(
            builder: (context, setModalState) {
              return Padding(
                padding: EdgeInsets.fromLTRB(
                  16,
                  16,
                  16,
                  MediaQuery.of(ctx).viewInsets.bottom + 16,
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        const Text(
                          'قائمة مهامي اليومية',
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        if (_tasks.isNotEmpty)
                          TextButton.icon(
                            onPressed: () {
                              final pending = _tasks
                                  .where((t) => !t.isDone)
                                  .map((t) => '- ${t.title}')
                                  .join('\n');
                              Navigator.pop(ctx);
                              if (pending.isNotEmpty) {
                                _sendMessage(
                                  customText:
                                      'رتّب لي هذه المهام حسب الأولوية واقترح لي خطة لإنجازها اليوم:\n$pending',
                                );
                              }
                            },
                            icon: const Icon(Icons.auto_awesome, size: 16),
                            label: const Text('رتّبها مع براء'),
                          ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: taskInput,
                            decoration: const InputDecoration(
                              hintText: 'أضف مهمة جديدة...',
                              border: OutlineInputBorder(),
                              isDense: true,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        FilledButton(
                          onPressed: () {
                            final text = taskInput.text.trim();
                            if (text.isEmpty) return;
                            setState(() {
                              _tasks.insert(
                                0,
                                DailyTaskItem(
                                  id: DateTime.now()
                                      .millisecondsSinceEpoch
                                      .toString(),
                                  title: text,
                                ),
                              );
                            });
                            setModalState(() {});
                            taskInput.clear();
                            _persistTasks();
                          },
                          child: const Text('إضافة'),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    if (_tasks.isEmpty)
                      const Padding(
                        padding: EdgeInsets.symmetric(vertical: 20),
                        child: Text(
                          'لا توجد مهام حالياً. أضف أول مهمة ليومك!',
                          style: TextStyle(color: Colors.white70),
                        ),
                      )
                    else
                      ConstrainedBox(
                        constraints: const BoxConstraints(maxHeight: 260),
                        child: ListView.builder(
                          shrinkWrap: true,
                          itemCount: _tasks.length,
                          itemBuilder: (context, index) {
                            final task = _tasks[index];
                            return CheckboxListTile(
                              value: task.isDone,
                              title: Text(
                                task.title,
                                style: TextStyle(
                                  decoration: task.isDone
                                      ? TextDecoration.lineThrough
                                      : null,
                                ),
                              ),
                              secondary: IconButton(
                                icon: const Icon(Icons.close, size: 18),
                                onPressed: () {
                                  setState(() => _tasks.removeAt(index));
                                  setModalState(() {});
                                  _persistTasks();
                                },
                              ),
                              onChanged: (val) {
                                setState(() => task.isDone = val ?? false);
                                setModalState(() {});
                                _persistTasks();
                              },
                            );
                          },
                        ),
                      ),
                  ],
                ),
              );
            },
          ),
        );
      },
    );
  }

  void _showApiKeyDialog() {
    final keyController = TextEditingController(text: getActiveGeminiApiKey());
    showDialog<void>(
      context: context,
      builder: (ctx) {
        return Directionality(
          textDirection: TextDirection.rtl,
          child: AlertDialog(
            title: const Text('إعداد مفتاح Gemini API'),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'الصق مفتاحك المقيد هنا لتفعيل الردود الحقيقية على هاتفك فقط:',
                  style: TextStyle(fontSize: 13.5),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: keyController,
                  obscureText: true,
                  decoration: const InputDecoration(
                    labelText: 'GEMINI_API_KEY',
                    border: OutlineInputBorder(),
                  ),
                ),
              ],
            ),
            actions: [
              TextButton(
                onPressed: () async {
                  await _saveKeyToDevice('');
                  if (ctx.mounted) Navigator.pop(ctx);
                  if (mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(content: Text('تم مسح المفتاح المحفوظ.')),
                    );
                  }
                },
                child: const Text('مسح'),
              ),
              TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('إلغاء'),
              ),
              FilledButton(
                onPressed: () async {
                  await _saveKeyToDevice(keyController.text);
                  if (ctx.mounted) Navigator.pop(ctx);
                  if (mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(
                        content: Text('تم حفظ المفتاح وتفعيل الردود الحقيقية!'),
                      ),
                    );
                  }
                },
                child: const Text('حفظ وتفعيل'),
              ),
            ],
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final isReady = getActiveGeminiApiKey().isNotEmpty;
    return Scaffold(
      appBar: AppBar(
        title: const Row(
          children: [
            Icon(Icons.smart_toy_rounded, color: Color(0xFF4FD1B5)),
            SizedBox(width: 8),
            Text(
              'براء | Baraa AI',
              style: TextStyle(fontWeight: FontWeight.bold, fontSize: 17.5),
            ),
          ],
        ),
        actions: [
          IconButton(
            tooltip: _autoSpeak ? 'إيقاف النطق التلقائي' : 'تفعيل النطق التلقائي',
            icon: Icon(
              _autoSpeak ? Icons.volume_up_rounded : Icons.volume_off_rounded,
              color: _autoSpeak ? const Color(0xFF4FD1B5) : Colors.white70,
            ),
            onPressed: () {
              setState(() => _autoSpeak = !_autoSpeak);
              _persistPrefs();
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(
                  content: Text(
                    _autoSpeak
                        ? 'تم تفعيل النطق الصوتي التلقائي للردود'
                        : 'تم إيقاف النطق التلقائي',
                  ),
                  duration: const Duration(seconds: 2),
                ),
              );
            },
          ),
          IconButton(
            tooltip: 'سجل المحادثات',
            icon: const Icon(Icons.history_rounded),
            onPressed: _showSessionsSheet,
          ),
          IconButton(
            tooltip: 'محادثة جديدة',
            icon: const Icon(Icons.add_comment_outlined),
            onPressed: _startNewSession,
          ),
          IconButton(
            tooltip: 'إعداد مفتاح API',
            icon: Icon(
              isReady ? Icons.vpn_key_rounded : Icons.vpn_key_outlined,
              color: isReady ? const Color(0xFF4FD1B5) : Colors.amberAccent,
            ),
            onPressed: _showApiKeyDialog,
          ),
        ],
      ),
      body: Column(
        children: [
          _buildFaceHeader(isReady),
          _buildModeChips(),
          _buildModeToolsBar(),
          Expanded(
            child: ListView.builder(
              controller: _scrollController,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              itemCount: _messages.length + (_isLoading ? 1 : 0),
              itemBuilder: (context, index) {
                if (index == _messages.length && _isLoading) {
                  return _buildThinkingBubble();
                }
                return _buildMessageBubble(_messages[index]);
              },
            ),
          ),
          _buildInputBar(),
        ],
      ),
    );
  }

  Widget _buildFaceHeader(bool isReady) {
    String statusText;
    switch (_faceMood) {
      case BaraaFaceMood.listening:
        statusText = 'أسمعك الآن... تكلّم بوضوح';
        break;
      case BaraaFaceMood.thinking:
        statusText = 'جاري التفكير وتجهيز الرد...';
        break;
      case BaraaFaceMood.speaking:
        statusText = 'براء يتحدث الآن...';
        break;
      case BaraaFaceMood.happy:
        statusText = 'جاهز لأي سؤال أو مهمة';
        break;
      case BaraaFaceMood.idle:
        statusText = isReady
            ? 'متصل ومفعّل • باللهجة اليمنية'
            : 'اضغط أيقونة المفتاح (🔑) بالأعلى للتفعيل';
        break;
    }

    return Container(
      margin: const EdgeInsets.fromLTRB(12, 6, 12, 4),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: const Color(0xFF152622),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: const Color(0xFF274A42)),
      ),
      child: Row(
        children: [
          AnimatedBuilder(
            animation: _faceController,
            builder: (context, child) {
              final pulse = _faceController.value;
              final scale = 1.0 + (pulse * 0.03);
              return Transform.scale(
                scale: scale,
                child: _BaraaAnimatedAvatar(
                  mood: _faceMood,
                  wave: pulse,
                ),
              );
            },
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'البراء (Baraa)',
                  style: TextStyle(
                    fontWeight: FontWeight.bold,
                    fontSize: 15.5,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  statusText,
                  style: TextStyle(
                    color: isReady
                        ? const Color(0xFF9DE2D2)
                        : Colors.amberAccent,
                    fontSize: 12.5,
                  ),
                ),
              ],
            ),
          ),
          if (_isSpeaking)
            IconButton.filledTonal(
              tooltip: 'إيقاف الصوت',
              onPressed: () => _flutterTts.stop(),
              icon: const Icon(Icons.stop_rounded, size: 20),
            ),
        ],
      ),
    );
  }

  Widget _buildModeChips() {
    return SizedBox(
      height: 40,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 2),
        itemCount: _modes.length,
        separatorBuilder: (_, __) => const SizedBox(width: 8),
        itemBuilder: (context, index) {
          final mode = _modes[index];
          final selected = mode == _selectedMode;
          return ChoiceChip(
            label: Text(mode, style: const TextStyle(fontSize: 12.5)),
            selected: selected,
            onSelected: (_) {
              setState(() => _selectedMode = mode);
            },
          );
        },
      ),
    );
  }

  Widget _buildModeToolsBar() {
    if (_selectedMode == 'توليد فكرة صورة/فيديو') {
      return SizedBox(
        height: 38,
        child: ListView.separated(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 2),
          itemCount: _sceneTemplates.length,
          separatorBuilder: (_, __) => const SizedBox(width: 6),
          itemBuilder: (context, index) {
            final tpl = _sceneTemplates[index];
            return ActionChip(
              avatar: const Icon(Icons.movie_creation_outlined, size: 15),
              label: Text(tpl['label']!, style: const TextStyle(fontSize: 11.5)),
              onPressed: () => _sendMessage(customText: tpl['prompt']),
            );
          },
        ),
      );
    }

    if (_selectedMode == 'مساعد يومي') {
      final pendingCount = _tasks.where((t) => !t.isDone).length;
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 2),
        child: Row(
          children: [
            ActionChip(
              avatar: const Icon(Icons.checklist_rounded, size: 16),
              label: Text(
                'مهامي اليومية ($pendingCount)',
                style: const TextStyle(fontSize: 12),
              ),
              onPressed: _showTasksSheet,
            ),
            const SizedBox(width: 8),
            ActionChip(
              avatar: const Icon(Icons.wb_sunny_outlined, size: 16),
              label: const Text('نظّم يومي', style: TextStyle(fontSize: 12)),
              onPressed: () => _sendMessage(
                customText:
                    'ساعدني أنظّم جدولي اليومي بين الشغل والراحة وتطوير نفسي بخطة عملية.',
              ),
            ),
          ],
        ),
      );
    }

    return SizedBox(
      height: 36,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        children: [
          const Center(
            child: Text(
              'طول الرد: ',
              style: TextStyle(fontSize: 12, color: Colors.white70),
            ),
          ),
          ..._lengths.map((len) {
            final active = _replyLength == len;
            return Padding(
              padding: const EdgeInsets.only(left: 6),
              child: FilterChip(
                label: Text(len, style: const TextStyle(fontSize: 11.5)),
                selected: active,
                visualDensity: VisualDensity.compact,
                onSelected: (_) {
                  setState(() => _replyLength = len);
                  _persistPrefs();
                },
              ),
            );
          }),
        ],
      ),
    );
  }

  Widget _buildMessageBubble(ChatMessageItem msg) {
    final alignment = msg.isUser ? Alignment.centerLeft : Alignment.centerRight;
    final bubbleColor =
        msg.isUser ? const Color(0xFF0E7C66) : const Color(0xFF1E2B28);
    final englishPrompt = !msg.isUser ? _extractEnglishPrompt(msg.text) : null;

    return Align(
      alignment: alignment,
      child: Container(
        constraints: BoxConstraints(
          maxWidth: MediaQuery.of(context).size.width * 0.84,
        ),
        margin: const EdgeInsets.symmetric(vertical: 5),
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: bubbleColor,
          borderRadius: BorderRadius.circular(16),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SelectableText(
              msg.text,
              style: const TextStyle(fontSize: 14.5, height: 1.5),
            ),
            if (!msg.isUser) ...[
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 4,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  InkWell(
                    onTap: () => _copyMessageText(msg.text),
                    child: const Padding(
                      padding: EdgeInsets.all(4),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.copy_rounded, size: 17),
                          SizedBox(width: 4),
                          Text('نسخ', style: TextStyle(fontSize: 12)),
                        ],
                      ),
                    ),
                  ),
                  InkWell(
                    onTap: () => _speakText(msg.text),
                    child: const Padding(
                      padding: EdgeInsets.all(4),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.volume_up_outlined, size: 18),
                          SizedBox(width: 4),
                          Text('استماع', style: TextStyle(fontSize: 12)),
                        ],
                      ),
                    ),
                  ),
                  if (englishPrompt != null)
                    InkWell(
                      onTap: () => _copyMessageText(
                        englishPrompt,
                        notice: 'تم نسخ البرومبت الإنجليزي فقط!',
                      ),
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 3,
                        ),
                        decoration: BoxDecoration(
                          color: const Color(0xFF144238),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: const Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(Icons.auto_fix_high, size: 15),
                            SizedBox(width: 4),
                            Text(
                              'نسخ البرومبت الإنجليزي',
                              style: TextStyle(fontSize: 11.5),
                            ),
                          ],
                        ),
                      ),
                    ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildThinkingBubble() {
    return Align(
      alignment: Alignment.centerRight,
      child: Container(
        margin: const EdgeInsets.symmetric(vertical: 6),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        decoration: BoxDecoration(
          color: const Color(0xFF1E2B28),
          borderRadius: BorderRadius.circular(16),
        ),
        child: const Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(
              width: 16,
              height: 16,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
            SizedBox(width: 10),
            Text('براء يفكر ويكتب الرد...'),
          ],
        ),
      ),
    );
  }

  Widget _buildInputBar() {
    return SafeArea(
      top: false,
      child: Container(
        padding: const EdgeInsets.fromLTRB(8, 6, 8, 8),
        decoration: const BoxDecoration(
          color: Color(0xFF121C1A),
          border: Border(top: BorderSide(color: Color(0xFF233834))),
        ),
        child: Row(
          children: [
            IconButton.filledTonal(
              tooltip: _isListening ? 'إيقاف الاستماع' : 'تحدث بالصوت',
              style: IconButton.styleFrom(
                backgroundColor: _isListening
                    ? Colors.redAccent.withOpacity(0.35)
                    : const Color(0xFF1C2C28),
              ),
              onPressed: _isLoading ? null : _toggleListening,
              icon: Icon(
                _isListening ? Icons.mic_rounded : Icons.mic_none_rounded,
                color: _isListening ? Colors.redAccent : const Color(0xFF4FD1B5),
              ),
            ),
            const SizedBox(width: 6),
            Expanded(
              child: TextField(
                controller: _textController,
                textInputAction: TextInputAction.send,
                maxLines: 4,
                minLines: 1,
                onSubmitted: (_) => _sendMessage(),
                decoration: InputDecoration(
                  hintText:
                      _isListening ? 'جاري الاستماع لصوتك...' : 'اكتب أو تكلم مع براء...',
                  filled: true,
                  fillColor: const Color(0xFF1C2C28),
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 10,
                  ),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(22),
                    borderSide: BorderSide.none,
                  ),
                ),
              ),
            ),
            const SizedBox(width: 6),
            IconButton.filled(
              tooltip: 'إرسال',
              onPressed: _isLoading ? null : () => _sendMessage(),
              icon: const Icon(Icons.send_rounded),
            ),
          ],
        ),
      ),
    );
  }
}

class _BaraaAnimatedAvatar extends StatelessWidget {
  final BaraaFaceMood mood;
  final double wave;

  const _BaraaAnimatedAvatar({
    required this.mood,
    required this.wave,
  });

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 58,
      height: 58,
      child: CustomPaint(
        painter: _BaraaFacePainter(mood: mood, wave: wave),
      ),
    );
  }
}

class _BaraaFacePainter extends CustomPainter {
  final BaraaFaceMood mood;
  final double wave;

  _BaraaFacePainter({required this.mood, required this.wave});

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final radius = size.width * 0.45;

    final facePaint = Paint()..color = const Color(0xFF1F4E44);

    final borderPaint = Paint()
      ..color = mood == BaraaFaceMood.listening
          ? Colors.redAccent
          : const Color(0xFF5CE1C6)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.2;

    canvas.drawCircle(center, radius, facePaint);
    canvas.drawCircle(center, radius, borderPaint);

    final eyePaint = Paint()..color = Colors.white;
    final eyeY = size.height * 0.42;
    final leftEyeX = size.width * 0.36;
    final rightEyeX = size.width * 0.64;

    if (mood == BaraaFaceMood.thinking) {
      canvas.drawLine(
        Offset(leftEyeX - 5, eyeY),
        Offset(leftEyeX + 5, eyeY - 2),
        eyePaint..strokeWidth = 2.2,
      );
      canvas.drawCircle(Offset(rightEyeX, eyeY), 3.5, eyePaint);
    } else if (mood == BaraaFaceMood.listening) {
      canvas.drawCircle(Offset(leftEyeX, eyeY), 4.2, eyePaint);
      canvas.drawCircle(Offset(rightEyeX, eyeY), 4.2, eyePaint);
    } else {
      canvas.drawCircle(Offset(leftEyeX, eyeY), 3.4, eyePaint);
      canvas.drawCircle(Offset(rightEyeX, eyeY), 3.4, eyePaint);
    }

    final mouthPaint = Paint()
      ..color = const Color(0xFF8CF2DC)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.4
      ..strokeCap = StrokeCap.round;

    final mouthRect = Rect.fromCenter(
      center: Offset(center.dx, size.height * 0.63),
      width: size.width * 0.34,
      height: mood == BaraaFaceMood.speaking ? 6 + (wave * 8) : 10,
    );

    if (mood == BaraaFaceMood.speaking) {
      canvas.drawOval(mouthRect, mouthPaint);
    } else {
      canvas.drawArc(mouthRect, 0.15 * math.pi, 0.7 * math.pi, false, mouthPaint);
    }
  }

  @override
  bool shouldRepaint(covariant _BaraaFacePainter oldDelegate) {
    return oldDelegate.mood != mood || oldDelegate.wave != wave;
  }
}
