import 'dart:typed_data';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_file_dialog/flutter_file_dialog.dart';
import 'subtitle_service.dart';
import 'video_info.dart';

const red = Color(0xFFC81024);
const silver = Color(0xFFC7CBD2);
const bg = Color(0xFF111216);

void main() => runApp(const OmegaSubApp());

class OmegaSubApp extends StatelessWidget {
  const OmegaSubApp({super.key});
  @override
  Widget build(BuildContext context) => MaterialApp(
        debugShowCheckedModeBanner: false,
        title: 'OmegaSub',
        theme: ThemeData(useMaterial3: true, brightness: Brightness.dark,
          scaffoldBackgroundColor: bg, colorScheme: ColorScheme.fromSeed(seedColor: red, brightness: Brightness.dark).copyWith(
            primary: red, onPrimary: Colors.white,
            primaryContainer: const Color(0xFF710B19), onPrimaryContainer: Colors.white,
            secondary: red, onSecondary: Colors.white,
            surface: bg, onSurface: silver,
            surfaceContainer: const Color(0xFF1C1D22),
            surfaceContainerHigh: const Color(0xFF25262B),
            onSurfaceVariant: silver,
          ),
          filledButtonTheme: FilledButtonThemeData(style: FilledButton.styleFrom(
            backgroundColor: red, foregroundColor: Colors.white,
            disabledBackgroundColor: const Color(0xFF55202A),
            disabledForegroundColor: const Color(0xFFBBA9AC),
            padding: const EdgeInsets.symmetric(vertical: 18),
          )),
          appBarTheme: const AppBarTheme(backgroundColor: bg, foregroundColor: silver),
          bottomSheetTheme: const BottomSheetThemeData(backgroundColor: Color(0xFF1C1D22), modalBackgroundColor: Color(0xFF1C1D22)),
          dialogTheme: const DialogThemeData(backgroundColor: Color(0xFF1C1D22)),
          drawerTheme: const DrawerThemeData(backgroundColor: Color(0xFF17181D), surfaceTintColor: Colors.transparent),
          textButtonTheme: TextButtonThemeData(style: TextButton.styleFrom(foregroundColor: red)),
          outlinedButtonTheme: OutlinedButtonThemeData(style: OutlinedButton.styleFrom(foregroundColor: red, side: const BorderSide(color: red))),
          cardTheme: CardThemeData(color: const Color(0xFF22252D)),
          inputDecorationTheme: const InputDecorationTheme(border: OutlineInputBorder())),
        home: const OmegaHome(),
      );
}

class OmegaHome extends StatefulWidget {
  const OmegaHome({super.key});
  @override
  State<OmegaHome> createState() => _OmegaHomeState();
}

class _OmegaHomeState extends State<OmegaHome> {
  VideoInfo? video;
  List<SubtitleEntry> results = [];
  SubtitleEntry? selected;
  bool busy = false;
  bool pickingVideo = false;
  String? alternateTitle;
  int _searchSequence = 0;
  bool automatic = true;
  String status = 'Selecione um vídeo para começar.';
  final queryController = TextEditingController();
  final alternateController = TextEditingController();

  @override
  void dispose() {
    queryController.dispose();
    alternateController.dispose();
    super.dispose();
  }

  Future<void> pickVideo() async {
    if (busy || pickingVideo) return;
    setState(() {
      pickingVideo = true;
      status = 'Abrindo seletor de vídeos... Aguarde.';
    });
    try {
      // Permite desenhar o indicador antes de abrir o seletor nativo.
      await Future<void>.delayed(const Duration(milliseconds: 80));
      final picked = await FilePicker.platform.pickFiles(
          type: FileType.custom,
          allowedExtensions: ['mp4', 'mkv', 'avi', 'mov', 'webm', 'm4v', 'wmv']);
      if (picked == null || picked.files.isEmpty) {
        if (mounted) setState(() => status = 'Seleção cancelada.');
        return;
      }
      if (mounted) setState(() => status = 'Identificando o vídeo selecionado...');
      final parsed = VideoInfo.parse(picked.files.single.name);
      if (!mounted) return;
      setState(() {
        video = parsed;
        alternateTitle = null;
        alternateController.clear();
        results = [];
        selected = null;
        queryController.text = parsed.title;
        status = 'Vídeo selecionado: ${parsed.fileName}';
      });
      if (mounted) setState(() => pickingVideo = false);
      if (automatic) await search();
    } catch (e) {
      if (mounted) setState(() => status = 'Erro ao selecionar vídeo: $e');
    } finally {
      if (mounted) setState(() => pickingVideo = false);
    }
  }

  Future<void> search() async {
    final v = video;
    if (v == null) {
      setState(() => status = 'Selecione um vídeo primeiro.');
      return;
    }
    final q = automatic ? v.title : queryController.text.trim();
    final target = q.isEmpty ? v : VideoInfo(v.fileName, q, v.year, v.season, v.episode);
    final searchId = ++_searchSequence;
    setState(() {
      busy = true;
      results = [];
      selected = null;
      status = 'Procurando legendas PT-BR...';
    });
    bool shouldAutoDownload = false;
    try {
      final list = await SubtitleService.search(target,
          alternateTitle: alternateTitle,
          onProgress: (message) {
            if (mounted && searchId == _searchSequence) {
              setState(() => status = message);
            }
          });
      if (!mounted) return;
      setState(() {
        results = list;
        selected = list.isEmpty ? null : list.first;
        shouldAutoDownload = automatic && list.isNotEmpty && list.first.score > 0;
        status = list.isEmpty
            ? 'A fonte respondeu, mas não foram encontradas legendas PT-BR prontas para esse título. Tente informar o título original no modo manual.'
            : '${list.length} legenda(s) encontrada(s).';
      });
    } catch (e) {
      if (mounted) {
        setState(() => status =
            'Busca indisponível: ${e.toString().replaceFirst('Bad state: ', '')}');
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
    if (mounted && shouldAutoDownload && searchId == _searchSequence) {
      await download();
    }
  }

  Future<void> download() async {
    final item = selected;
    if (item == null || video == null) return;
    setState(() {
      busy = true;
      status = 'Baixando legenda...';
    });
    try {
      final Uint8List bytes = await SubtitleService.download(item);
      final filename = '${video!.fileName.replaceFirst(RegExp(r'\.[^.]+$'), '')}.srt';
      String? path;
      try {
        final saved = await const MethodChannel('omegasub/storage')
            .invokeMethod<String>('saveBesideVideo', {
              'bytes': bytes,
              'filename': filename,
              'videoFilename': video!.fileName,
            });
        path = saved == 'saved' ? filename : null;
      } on PlatformException catch (e) {
        if (e.code == 'WRONG_FOLDER') {
          if (mounted) setState(() => status = e.message ?? 'Selecione a pasta do vídeo.');
          return;
        }
        // Se o armazenamento nativo não estiver disponível, mantém a opção manual.
        if (e.code != 'MissingPluginException') rethrow;
        path = await FlutterFileDialog.saveFile(
            params: SaveFileDialogParams(data: bytes, fileName: filename));
      } on MissingPluginException {
        path = await FlutterFileDialog.saveFile(
            params: SaveFileDialogParams(data: bytes, fileName: filename));
      }
      if (mounted) {
        setState(() => status = path == null
            ? 'Salvamento cancelado.'
            : 'Legenda salva com sucesso!');
      }
    } catch (e) {
      if (mounted) setState(() => status = 'Falha no download: $e');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(
            title: const Row(mainAxisSize: MainAxisSize.min, children: [
              Text('Ω', style: TextStyle(color: red, fontSize: 32, fontWeight: FontWeight.bold)),
              SizedBox(width: 10),
              Text('OmegaSub'),
            ]),
            backgroundColor: bg),
        body: SafeArea(
          child: ListView(
            padding: const EdgeInsets.all(18),
            children: [
              Center(
                  child: Image.asset('assets/images/omegasub.png',
                      height: 112, width: 112)),
              const SizedBox(height: 12),
              const Center(
                  child: Text('OmegaSub',
                      textAlign: TextAlign.center,
                      style: TextStyle(fontSize: 23, fontWeight: FontWeight.bold))),
              const SizedBox(height: 5),
              const Center(
                  child: Text('Android · Simples, rápido e sem cadastro',
                      style: TextStyle(color: silver))),
              const SizedBox(height: 24),
              FilledButton.icon(
                  onPressed: busy || pickingVideo ? null : pickVideo,
                  icon: const Icon(Icons.video_file),
                  label: const Text('Selecionar vídeo')),
              if (pickingVideo) ...[
                const SizedBox(height: 10),
                const LinearProgressIndicator(),
                const SizedBox(height: 5),
                const Text('Carregando seletor de vídeos... Aguarde.',
                    style: TextStyle(color: silver)),
              ],
              const SizedBox(height: 12),
              Text(video == null
                  ? 'Nenhum vídeo selecionado'
                  : 'Selecionado: ${video!.fileName}', maxLines: 3),
              if (video != null) ...[
                const SizedBox(height: 12),
                Text(
                    'Identificado: ${video!.title}${video!.year == null ? '' : ' (${video!.year})'}${video!.isEpisode ? ' · S${video!.season}E${video!.episode}' : ''}',
                    style: const TextStyle(color: silver)),
              ],
              const SizedBox(height: 20),
              const Text('Modo:',
                  style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold)),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(automatic ? 'Automático (padrão)' : 'Manual'),
                subtitle: Text(automatic
                    ? 'A busca inicia ao selecionar o vídeo.'
                    : 'Digite ou corrija o título antes de buscar.'),
                value: automatic,
                onChanged: busy || pickingVideo ? null : (value) => setState(() => automatic = value),
              ),
              if (!automatic) ...[
                const SizedBox(height: 10),
                TextField(
                    controller: queryController,
                    textInputAction: TextInputAction.search,
                    onSubmitted: (_) { if (!busy) search(); },
                    decoration: const InputDecoration(
                        labelText: 'Título para pesquisa',
                        border: OutlineInputBorder(),
                        prefixIcon: Icon(Icons.search))),
                const SizedBox(height: 10),
                TextField(
                  controller: alternateController,
                  onChanged: (value) => alternateTitle = value.trim().isEmpty ? null : value.trim(),
                  decoration: const InputDecoration(
                    labelText: 'Título original / alternativo (opcional)',
                    hintText: 'Ex.: The Odyssey',
                    border: OutlineInputBorder(),
                    prefixIcon: Icon(Icons.translate),
                  ),
                ),
              ],
              const SizedBox(height: 12),
              FilledButton.icon(
                  onPressed: busy || pickingVideo ? null : search,
                  icon: const Icon(Icons.search),
                  label: const Text('Buscar legendas PT-BR')),
              const SizedBox(height: 14),
              if (busy) const LinearProgressIndicator(),
              const SizedBox(height: 8),
              Text(status, style: const TextStyle(color: silver)),
              const SizedBox(height: 22),
              const Text('Resultados',
                  style: TextStyle(fontSize: 21, fontWeight: FontWeight.bold)),
              const SizedBox(height: 8),
              for (final item in results)
                Card(
                  child: RadioListTile<SubtitleEntry>(
                    value: item,
                    groupValue: selected,
                    onChanged: busy ? null : (value) => setState(() => selected = value),
                    title: Text(item.release),
                    subtitle: Text(
                        '${item.provider} · PT-BR · compatibilidade ${item.score}'),
                  ),
                ),
              const SizedBox(height: 10),
              FilledButton.icon(
                  onPressed: busy || selected == null ? null : download,
                  icon: const Icon(Icons.download),
                  label: const Text('Baixar legenda selecionada')),

            ],
          ),
        ),
      );
}
