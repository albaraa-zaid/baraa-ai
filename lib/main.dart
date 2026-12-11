import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;

const String _envGeminiApiKey = String.fromEnvironment('GEMINI_API_KEY');
const String _geminiModel = 'gemini-2.5-flash';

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
}

enum BaraaFaceMood {
  idle,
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

  final List<ChatMessageItem> _messages = [
    ChatMessageItem(
      text:
          'يا هلا والله ومسهلا! أنا براء، مساعدك الذكي باللهجة اليمنية. اضغط أيقونة المفتاح في الأعلى لإدخال مفتاحك وتفعيل الردود الحقيقية.',
      isUser: false,
      timestamp: DateTime.now(),
      modeTag: 'ترحيب',
    ),
  ];

  String _selectedMode = 'محادثة يمنية';
  bool _isLoading = false;
  BaraaFaceMood _faceMood = BaraaFaceMood.idle;

  final List<String> _modes = [
    'محادثة يمنية',
    'توليد فكرة صورة/فيديو',
    'مساعد يومي',
  ];

  @override
  void initState() {
    super.initState();
    _faceController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1400),
    )..repeat(reverse: true);
    _loadSavedKeyFromDevice();
  }

  File _getLocalKeyFile() {
    final sep = Platform.pathSeparator;
    return File('${Directory.systemTemp.path}${sep}baraa_local_key.txt');
  }

  Future<void> _loadSavedKeyFromDevice() async {
    try {
      final file = _getLocalKeyFile();
      if (await file.exists()) {
        final saved = (await file.readAsString()).trim();
        if (saved.isNotEmpty && mounted) {
          setState(() {
            _runtimeApiKey = saved;
          });
        }
      }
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
    _faceController.dispose();
    _textController.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  String _buildSystemPrompt() {
    switch (_selectedMode) {
      case 'توليد فكرة صورة/فيديو':
        return 'أنت "براء"، مساعد إبداعي باللهجة اليمنية. عندما يطلب المستخدم فكرة صورة أو مشهد فيديو، اكتب وصفاً بصرياً واضحاً ومفصلاً (المشهد، الإضاءة، الزاوية، الحركة، والأسلوب) باللهجة اليمنية مع إمكانية إضافة برومبت إنجليزي مختصر يساعد في أدوات التصميم.';
      case 'مساعد يومي':
        return 'أنت "براء"، مساعد عملي منظم باللهجة اليمنية. ساعد المستخدم في ترتيب مهامه، يومه، رسائله، أو قراراته السريعة بأسلوب واضح ومباشر بدون تعقيد.';
      case 'محادثة يمنية':
      default:
        return 'أنت "براء" (Baraa)، مساعد ذكي يمني ودود ولبق. تحدّث بلهجة يمنية طبيعية ومفهومة للجميع (مثل: يا هلا، تمام، وش أخبارك، إن شاء الله، تمام التمام)، وكن مفيداً، مختصراً، ومحترماً.';
    }
  }

  Future<void> _copyMessageText(
    String text, {
    String notice = 'تم نسخ الرد إلى الحافظة.',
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

    final parts = [
      {'text': prompt},
    ];

    final payload = {
      'contents': [
        {
          'role': 'user',
          'parts': parts,
        }
      ],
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

    setState(() {
      _messages.add(
        ChatMessageItem(
          text: rawText,
          isUser: true,
          timestamp: DateTime.now(),
          modeTag: _selectedMode,
        ),
      );
      _textController.clear();
      _isLoading = true;
      _faceMood = BaraaFaceMood.thinking;
    });

    _scrollToBottom();

    final replyText = await _callGeminiApi(
      prompt: rawText,
      systemInstruction: _buildSystemPrompt(),
    );

    if (!mounted) return;

    setState(() {
      _messages.add(
        ChatMessageItem(
          text: replyText,
          isUser: false,
          timestamp: DateTime.now(),
          modeTag: _selectedMode,
        ),
      );
      _isLoading = false;
      _faceMood = BaraaFaceMood.happy;
    });

    _scrollToBottom();

    await Future<void>.delayed(const Duration(seconds: 2));
    if (mounted && !_isLoading) {
      setState(() => _faceMood = BaraaFaceMood.idle);
    }
  }

  void _scrollToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scrollController.hasClients) {
        _scrollController.animateTo(
          _scrollController.position.maxScrollExtent + 140,
          duration: const Duration(milliseconds: 300),
          curve: Curves.easeOut,
        );
      }
    });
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
              style: TextStyle(fontWeight: FontWeight.bold, fontSize: 18),
            ),
          ],
        ),
        actions: [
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
      case BaraaFaceMood.thinking:
        statusText = 'جاري التفكير وتجهيز الرد...';
        break;
      case BaraaFaceMood.speaking:
        statusText = 'براء يتفاعل الآن...';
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
      margin: const EdgeInsets.fromLTRB(12, 8, 12, 4),
      padding: const EdgeInsets.all(12),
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
                    fontSize: 16,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  statusText,
                  style: TextStyle(
                    color: isReady
                        ? const Color(0xFF9DE2D2)
                        : Colors.amberAccent,
                    fontSize: 13,
                  ),
                ),
              ],
            ),
          ),
          ActionChip(
            avatar: const Icon(Icons.auto_awesome, size: 16),
            label: const Text('فكرة مشهد', style: TextStyle(fontSize: 12)),
            onPressed: () {
              setState(() => _selectedMode = 'توليد فكرة صورة/فيديو');
              _sendMessage(
                customText:
                    'عطني فكرة مشهد فيديو أو صورة إبداعية بأجواء يمنية جميلة مع وصف تفصيلي.',
              );
            },
          ),
        ],
      ),
    );
  }

  Widget _buildModeChips() {
    return SizedBox(
      height: 42,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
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

  Widget _buildMessageBubble(ChatMessageItem msg) {
    final alignment = msg.isUser ? Alignment.centerLeft : Alignment.centerRight;
    final bubbleColor =
        msg.isUser ? const Color(0xFF0E7C66) : const Color(0xFF1E2B28);

    return Align(
      alignment: alignment,
      child: Container(
        constraints: BoxConstraints(
          maxWidth: MediaQuery.of(context).size.width * 0.82,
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
              const SizedBox(height: 6),
              InkWell(
                onTap: () => _copyMessageText(msg.text),
                child: const Padding(
                  padding: EdgeInsets.all(4),
                  child: Icon(Icons.copy_rounded, size: 18),
                ),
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
            Text('براء يكتب الرد...'),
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
            Expanded(
              child: TextField(
                controller: _textController,
                textInputAction: TextInputAction.send,
                maxLines: 4,
                minLines: 1,
                onSubmitted: (_) => _sendMessage(),
                decoration: InputDecoration(
                  hintText: 'اكتب لبراء...',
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
      width: 62,
      height: 62,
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
      ..color = const Color(0xFF5CE1C6)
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
