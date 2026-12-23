import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_tts/flutter_tts.dart';
import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';
import 'package:image_cropper/image_cropper.dart';
import 'package:image_picker/image_picker.dart';
import 'package:shared_preferences/shared_preferences.dart';

// nama, latar, teks, aksen
const themes = [
  ('Terang Bersih', Color(0xFFFAFAFA), Color(0xFF121212), Color(0xFF0B57D0)),
  ('Sepia Hangat', Color(0xFFF4ECD8), Color(0xFF2C221E), Color(0xFF0B57D0)),
  ('Pastel Lembut', Color(0xFFE8F1F2), Color(0xFF1B262C), Color(0xFF0B57D0)),
  ('Gelap Kontras', Color(0xFF000000), Color(0xFFFFE066), Color(0xFFFFE066)),
];

late SharedPreferences store;
final settings = ValueNotifier<Map<String, dynamic>>({
  'theme': 0, 'size': 18.0, 'line': 1.5, 'letter': 0.5, 'margin': 20.0,
  'font': 'sans-serif', 'rate': 1.0, 'lang': 'id-ID', 'ruler': false,
});

void setPref(String key, dynamic value) {
  settings.value = {...settings.value, key: value};
  store.setString('settings', jsonEncode(settings.value));
}

List<Map<String, dynamic>> loadDocs() =>
    (jsonDecode(store.getString('docs') ?? '[]') as List).cast<Map<String, dynamic>>();
Future<void> saveDocs(List<Map<String, dynamic>> docs) =>
    store.setString('docs', jsonEncode(docs));

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  store = await SharedPreferences.getInstance();
  final saved = store.getString('settings');
  if (saved != null) settings.value = {...settings.value, ...jsonDecode(saved)};
  runApp(ValueListenableBuilder(
    valueListenable: settings,
    builder: (_, s, __) {
      final t = themes[s['theme'] as int];
      final dark = s['theme'] == 3;
      return MaterialApp(
        title: 'BacaNyaman',
        debugShowCheckedModeBanner: false,
        theme: ThemeData(
          colorScheme: ColorScheme.fromSeed(
            seedColor: t.$4,
            brightness: dark ? Brightness.dark : Brightness.light,
          ).copyWith(primary: t.$4, onPrimary: dark ? Colors.black : Colors.white,
              surface: t.$2, onSurface: t.$3),
          scaffoldBackgroundColor: t.$2,
        ),
        home: const Home(),
      );
    },
  ));
}

void toast(BuildContext c, String m) =>
    ScaffoldMessenger.of(c).showSnackBar(SnackBar(content: Text(m)));

Future<bool> confirm(BuildContext c, String q) async =>
    await showDialog<bool>(
      context: c,
      builder: (d) => AlertDialog(content: Text(q), actions: [
        TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Batal')),
        FilledButton(onPressed: () => Navigator.pop(d, true), child: const Text('Hapus')),
      ]),
    ) ?? false;

// Gabungkan baris cetak; "anak-\nanak" tetap bertanda hubung.
String tidy(String s) => s
    .replaceAllMapped(RegExp(r'(\w+)-\n(\w+)'),
        (m) => m[1]!.toLowerCase() == m[2]!.toLowerCase() ? '${m[1]}-${m[2]}' : '${m[1]}${m[2]}')
    .replaceAll('\n', ' ');

class Home extends StatefulWidget {
  const Home({super.key});
  @override
  State<Home> createState() => _HomeState();
}

class _HomeState extends State<Home> {
  String query = '';
  String? label;
  bool busy = false;

  Future<void> open(Widget page) async {
    await Navigator.push(context, MaterialPageRoute(builder: (_) => page));
    if (mounted) setState(() {});
  }

  Future<void> scan(ImageSource source) async {
    String? photo, cropped;
    final ocr = TextRecognizer(script: TextRecognitionScript.latin);
    try {
      photo = (await ImagePicker().pickImage(source: source))?.path;
      if (photo == null) return;
      cropped = (await ImageCropper().cropImage(sourcePath: photo, uiSettings: [
        AndroidUiSettings(toolbarTitle: 'Potong & luruskan', lockAspectRatio: false),
      ]))?.path;
      if (cropped == null) return;
      setState(() => busy = true);
      final result = await ocr.processImage(InputImage.fromFilePath(cropped));
      final text = result.blocks.map((b) => tidy(b.text)).join('\n\n');
      if (!mounted) return;
      if (text.trim().isEmpty) {
        toast(context, '⚠ Teks tidak terbaca. Cari cahaya terang lalu foto ulang.');
        return;
      }
      HapticFeedback.mediumImpact();
      setState(() => busy = false);
      open(Review(text)); // tanpa await, supaya foto langsung dihapus
    } catch (e) {
      if (mounted) toast(context, '⚠ Gagal memindai. Periksa izin lalu coba lagi.');
    } finally {
      ocr.close();
      // Hapus foto mentah (salinan milik aplikasi, bukan yang di galeri).
      for (final p in [photo, cropped]) {
        if (p != null && File(p).existsSync()) File(p).deleteSync();
      }
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final docs = loadDocs();
    final labels = {for (final d in docs) if (d['label'] != '') d['label'] as String};
    if (!labels.contains(label)) label = null;
    final shown = docs.where((d) =>
        (label == null || d['label'] == label) &&
        '${d['title']} ${d['text']}'.toLowerCase().contains(query.toLowerCase())).toList();
    return Scaffold(
      appBar: AppBar(title: const Text('BacaNyaman'), actions: [
        IconButton(tooltip: 'Pengaturan', icon: const Icon(Icons.settings),
            onPressed: () => open(const Settings())),
      ]),
      body: Column(children: [
        if (busy) const LinearProgressIndicator(),
        Padding(
          padding: const EdgeInsets.all(16),
          child: TextField(
            decoration: const InputDecoration(
                labelText: 'Cari bacaan', prefixIcon: Icon(Icons.search)),
            onChanged: (v) => setState(() => query = v),
          ),
        ),
        Wrap(spacing: 8, children: [
          for (final l in labels)
            FilterChip(label: Text(l), selected: label == l,
                onSelected: (on) => setState(() => label = on ? l : null)),
        ]),
        Expanded(
          child: shown.isEmpty
              ? const Center(child: Text('Belum ada bacaan. Pindai halaman pertamamu.'))
              : ListView(padding: const EdgeInsets.only(bottom: 160), children: [
                  for (final d in shown)
                    ListTile(
                      title: Text(d['title']),
                      subtitle: Text('${d['label']}  ${d['text']}',
                          maxLines: 2, overflow: TextOverflow.ellipsis),
                      onTap: () => open(Reader(d['text'])),
                      trailing: IconButton(
                        tooltip: 'Hapus bacaan',
                        icon: const Icon(Icons.delete_outline),
                        onPressed: () async {
                          if (!await confirm(context, 'Hapus "${d['title']}"?')) return;
                          await saveDocs(loadDocs()..removeWhere((x) => x['id'] == d['id']));
                          setState(() {});
                        },
                      ),
                    ),
                ]),
        ),
      ]),
      floatingActionButton: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.end, children: [
        FloatingActionButton.small(heroTag: 'g', tooltip: 'Pilih dari galeri',
            onPressed: busy ? null : () => scan(ImageSource.gallery),
            child: const Icon(Icons.photo_library)),
        const SizedBox(height: 12),
        FloatingActionButton.extended(heroTag: 'c',
            onPressed: busy ? null : () => scan(ImageSource.camera),
            icon: const Icon(Icons.camera_alt), label: const Text('Pindai Halaman')),
      ]),
    );
  }
}

class Review extends StatefulWidget {
  const Review(this.text, {super.key});
  final String text;
  @override
  State<Review> createState() => _ReviewState();
}

class _ReviewState extends State<Review> {
  late final body = TextEditingController(text: widget.text);
  final title = TextEditingController();
  final label = TextEditingController();

  @override
  void dispose() {
    body.dispose();
    title.dispose();
    label.dispose();
    super.dispose();
  }

  Future<void> save() async {
    final name = title.text.trim();
    await saveDocs([
      {
        'id': DateTime.now().microsecondsSinceEpoch,
        'title': name.isEmpty ? 'Tanpa judul' : name,
        'label': label.text.trim(),
        'text': body.text,
      },
      ...loadDocs(),
    ]);
    HapticFeedback.lightImpact();
    if (mounted) toast(context, '✓ Tersimpan');
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Tinjau & Koreksi'), actions: [
          TextButton.icon(onPressed: save, icon: const Icon(Icons.save), label: const Text('Simpan')),
        ]),
        body: ListView(padding: const EdgeInsets.all(20), children: [
          TextField(controller: title, decoration: const InputDecoration(labelText: 'Judul')),
          TextField(controller: label, decoration: const InputDecoration(labelText: 'Mata pelajaran')),
          const SizedBox(height: 16),
          TextField(controller: body, maxLines: null,
              style: const TextStyle(fontSize: 18, height: 1.5)),
        ]),
        bottomNavigationBar: SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: FilledButton.icon(
              onPressed: () => Navigator.push(context,
                  MaterialPageRoute(builder: (_) => Reader(body.text))),
              icon: const Icon(Icons.menu_book),
              label: const Text('Mulai Baca'),
            ),
          ),
        ),
      );
}

class Reader extends StatefulWidget {
  const Reader(this.text, {super.key});
  final String text;
  @override
  State<Reader> createState() => _ReaderState();
}

class _ReaderState extends State<Reader> {
  final tts = FlutterTts();
  late final sentences = widget.text
      .split(RegExp(r'(?<=[.!?])\s+|\n+'))
      .where((s) => s.trim().isNotEmpty)
      .toList();
  late final keys = [for (final _ in sentences) GlobalKey()];
  int current = 0, run = 0;
  bool playing = false, bar = true;
  double rulerY = 200;

  Future<void> stop() async {
    run++;
    await tts.stop();
    if (mounted) setState(() => playing = false);
  }

  Future<void> play(int from) async {
    await stop();
    final mine = run;
    final lang = settings.value['lang'] as String;
    if (await tts.isLanguageAvailable(lang) != true) {
      if (mounted) toast(context, '⚠ Suara $lang belum ada. Unduh di pengaturan Teks-ke-suara ponsel.');
      return;
    }
    await tts.setLanguage(lang);
    // Di Android, 0.5 pada flutter_tts setara kecepatan normal.
    await tts.setSpeechRate(0.5 * (settings.value['rate'] as num));
    await tts.awaitSpeakCompletion(true);
    if (!mounted || mine != run) return;
    HapticFeedback.lightImpact();
    setState(() => playing = true);
    for (var i = from; i < sentences.length && mine == run; i++) {
      setState(() => current = i);
      final c = keys[i].currentContext;
      if (c != null && c.mounted) {
        Scrollable.ensureVisible(c, alignment: .3, duration: const Duration(milliseconds: 300));
      }
      await tts.speak(sentences[i]);
      if (!mounted) return;
    }
    if (mine == run) setState(() { playing = false; current = 0; });
  }

  @override
  void dispose() {
    run++;
    tts.stop();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
        valueListenable: settings,
        builder: (context, s, _) {
          final color = Theme.of(context).colorScheme;
          final size = (s['size'] as num).toDouble();
          final band = size * (s['line'] as num) * 2.2;
          return Scaffold(
            appBar: AppBar(title: const Text('Baca'), actions: [
              IconButton(tooltip: 'Sembunyikan atau tampilkan kendali',
                  icon: Icon(bar ? Icons.fullscreen : Icons.fullscreen_exit),
                  onPressed: () => setState(() => bar = !bar)),
            ]),
            body: LayoutBuilder(builder: (_, box) {
              final max = (box.maxHeight - band).clamp(0.0, double.infinity);
              final y = rulerY.clamp(0.0, max);
              final shade = IgnorePointer(child: ColoredBox(color: color.surface.withValues(alpha: .82)));
              return Stack(children: [
                SingleChildScrollView(
                  padding: EdgeInsets.fromLTRB((s['margin'] as num).toDouble(), 16,
                      (s['margin'] as num).toDouble(), box.maxHeight / 2),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                    for (var i = 0; i < sentences.length; i++)
                      InkWell(
                        key: keys[i],
                        onTap: () => play(i),
                        child: Container(
                          padding: const EdgeInsets.symmetric(vertical: 4),
                          decoration: BoxDecoration(
                            border: Border(left: BorderSide(width: 4,
                                color: playing && i == current ? color.primary : Colors.transparent)),
                            color: playing && i == current ? color.primary.withValues(alpha: .2) : null,
                          ),
                          child: Text(sentences[i], style: TextStyle(
                            fontFamily: s['font'], fontSize: size, color: color.onSurface,
                            height: (s['line'] as num).toDouble(),
                            letterSpacing: (s['letter'] as num).toDouble(),
                          )),
                        ),
                      ),
                  ]),
                ),
                if (s['ruler']) ...[
                  Positioned(top: 0, left: 0, right: 0, height: y, child: shade),
                  Positioned(top: y + band, left: 0, right: 0, bottom: 0, child: shade),
                  Positioned(
                    top: y, right: 0, width: 48, height: band,
                    child: GestureDetector(
                      onVerticalDragUpdate: (d) => setState(() => rulerY = y + d.delta.dy),
                      child: Icon(Icons.drag_handle, color: color.primary,
                          semanticLabel: 'Geser penggaris fokus'),
                    ),
                  ),
                ],
              ]);
            }),
            bottomNavigationBar: !bar ? null : BottomAppBar(
              child: Row(mainAxisAlignment: MainAxisAlignment.spaceEvenly, children: [
                FilledButton.icon(
                  onPressed: () => playing ? stop() : play(current),
                  icon: Icon(playing ? Icons.pause : Icons.play_arrow),
                  label: Text(playing ? 'Jeda' : 'Putar'),
                ),
                TextButton(
                  onPressed: () => showModalBottomSheet(context: context,
                      isScrollControlled: true, builder: (_) => const SafeArea(child: Display())),
                  child: const Text('Aa Tampilan'),
                ),
              ]),
            ),
          );
        },
      );
}

class Display extends StatelessWidget {
  const Display({super.key});

  Widget slider(Map s, String key, String name, double min, double max, int steps) {
    final v = (s[key] as num).toDouble();
    return Row(children: [
      SizedBox(width: 110, child: Text('$name\n${v.toStringAsFixed(2)}')),
      Expanded(child: Slider(value: v, min: min, max: max, divisions: steps,
          label: v.toStringAsFixed(2), onChanged: (x) => setPref(key, x))),
    ]);
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
        valueListenable: settings,
        builder: (_, s, __) => ConstrainedBox(
          constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * .7),
          child: ListView(shrinkWrap: true, padding: const EdgeInsets.all(16), children: [
            Wrap(spacing: 8, children: [
              for (var i = 0; i < themes.length; i++)
                ChoiceChip(label: Text(themes[i].$1), selected: s['theme'] == i,
                    onSelected: (_) => setPref('theme', i)),
            ]),
            Wrap(spacing: 8, children: [
              for (final f in const {'sans-serif': 'Sans', 'serif': 'Serif', 'monospace': 'Mono'}.entries)
                ChoiceChip(label: Text(f.value), selected: s['font'] == f.key,
                    onSelected: (_) => setPref('font', f.key)),
            ]),
            slider(s, 'size', 'Ukuran', 14, 32, 18),
            slider(s, 'line', 'Antarbaris', 1.5, 2, 5),
            slider(s, 'letter', 'Antarhuruf', 0, 3, 12),
            slider(s, 'margin', 'Margin', 20, 48, 7),
            slider(s, 'rate', 'Kecepatan', .75, 1.5, 3),
            SwitchListTile(title: const Text('Penggaris fokus'), value: s['ruler'],
                onChanged: (v) => setPref('ruler', v)),
          ]),
        ),
      );
}

class Settings extends StatelessWidget {
  const Settings({super.key});
  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Pengaturan & Bantuan')),
        body: ValueListenableBuilder(
          valueListenable: settings,
          builder: (_, s, __) => ListView(padding: const EdgeInsets.all(16), children: [
            const Text('Perubahan tersimpan otomatis. Ketuk kalimat saat membaca untuk memutar dari situ.'),
            SwitchListTile(title: const Text('Suara Bahasa Inggris'),
                subtitle: const Text('Mati = Bahasa Indonesia'),
                value: s['lang'] == 'en-US',
                onChanged: (v) => setPref('lang', v ? 'en-US' : 'id-ID')),
            const Display(),
            OutlinedButton.icon(
              icon: const Icon(Icons.delete_forever),
              label: const Text('Hapus semua bacaan'),
              onPressed: () async {
                if (!await confirm(context, 'Hapus semua bacaan tersimpan?')) return;
                await store.remove('docs');
                if (context.mounted) toast(context, '✓ Semua bacaan dihapus');
              },
            ),
          ]),
        ),
      );
}
