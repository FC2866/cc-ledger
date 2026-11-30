import 'dart:io';

import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';

/// 把导出的文本落成文件（指令 22 四②）。
///
/// 目录策略与设置页的 JSON 导出保持一致：优先 App 的 databases 目录
/// （那里稳定可写、用户也能通过文件管理器找到），取不到时回落系统临时目录。
/// 两条路都失败才向上抛 —— 调用方据此提示用户。
class ExportHelper {
  const ExportHelper._();

  /// 写一个 UTF-8 文本文件，返回绝对路径。
  ///
  /// [content] 应当已经包含所需的 BOM（CSV 由 [CsvExporter] 自带）。
  static Future<String> writeText({
    required String content,
    required String fileName,
  }) async {
    final String dir = await _targetDirectory();
    final File file = File(p.join(dir, fileName));
    await file.parent.create(recursive: true);
    await file.writeAsString(content, flush: true);
    return file.path;
  }

  /// 列出这个 App 曾经导出过的 CSV（V10 二：导入的入口之一）。
  ///
  /// 【为什么按目录扫而不是让用户选文件】工程里没有 file_picker，
  /// 加一个插件只为选文件不划算，而且系统选择器在部分国产 ROM 上
  /// 会把 databases 目录整个隐藏掉 —— 用户看得见「已导出」，却选不到。
  /// 自己列目录，路径就写在提示里，两边对得上。
  static Future<List<File>> listCsvFiles() async {
    final String dir = await _targetDirectory();
    final Directory folder = Directory(dir);
    if (!folder.existsSync()) return const <File>[];
    final List<File> files = folder
        .listSync()
        .whereType<File>()
        .where((File f) => f.path.toLowerCase().endsWith('.csv'))
        .toList();
    files.sort((File a, File b) => b.statSync().modified.compareTo(
          a.statSync().modified,
        ));
    return files;
  }

  /// 导出的文件都落在这里，界面上要把路径告诉用户。
  static Future<String> targetDirectory() => _targetDirectory();

  /// 把路径复制到剪贴板，返回是否成功。
  ///
  /// 【为什么给「复制路径」而不是「打开所在文件夹」】打开目录要 FileProvider
  /// 与额外权限，而国产 ROM 常常把 databases 目录整个藏起来 —— 按钮给了
  /// 也打不开。复制一段路径，粘到文件管理器的地址栏里就能到，代价只是
  /// 用户多按一次粘贴。
  static Future<bool> copyPath(String path) async {
    try {
      await Clipboard.setData(ClipboardData(text: path));
      return true;
    } catch (_) {
      return false;
    }
  }

  static Future<String> _targetDirectory() async {
    try {
      return await getDatabasesPath();
    } catch (_) {
      return Directory.systemTemp.path;
    }
  }
}
