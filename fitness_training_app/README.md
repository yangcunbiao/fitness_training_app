# 训练记录

Flutter 与 Dart 编写的 Android、iOS 健身训练记录 App。训练、模板、动作配置和草稿均保存在设备本地的 SQLite。首次运行导入交互 Demo 内的 45 个动作和 6 场历史训练，保留原始重量口径、日期和次数的缺失状态。

## 本地运行

项目通过 Flutter 3.50.1 工具链校验。SDK 可以独立放在开发环境目录中，工程不包含 SDK。

```powershell
flutter pub get
flutter analyze
flutter test
flutter devices
flutter run -d <设备ID>
```

Android 调试需要 Android SDK 和模拟器或开启 USB 调试的真机。iOS 构建、模拟器和真机调试需要 macOS 与 Xcode。

## 从哪开始

- 在「操作」新建训练，从空白、同部位模板或已完成历史选择来源。
- 在动作详情录入重量和次数，确认每组。添加新组沿用上一组的组型、对数和实际动作，成绩留空。
- 可从「操作 → 继续训练」打开未完成草稿。训练完成后，首页会更新报表。
- 首页右上角可保存或分享 Excel。Excel 包含全部已完成训练、旧数据、逐对明细、心得及字段说明。

数据模型在 `lib/database.dart`，训练规则和迁移种子导入在 `lib/training_store.dart`，首页与工作簿共用 `lib/report.dart` 的分析逻辑。

