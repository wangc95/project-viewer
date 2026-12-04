import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'design_system.dart';

class ResourceFilterHeader extends StatelessWidget {
  const ResourceFilterHeader({
    super.key,
    required this.label,
    required this.width,
    required this.resources,
    required this.value,
    required this.onChanged,
  });

  final String label;
  final double width;
  final List<String> resources;
  final String? value;
  final ValueChanged<String?>? onChanged;

  Future<void> _showFilter(BuildContext context) async {
    final navigator = Navigator.of(context);
    final box = context.findRenderObject()! as RenderBox;
    final overlay = navigator.overlay!.context.findRenderObject()! as RenderBox;
    final anchor = box.localToGlobal(Offset.zero, ancestor: overlay) & box.size;
    final themes = InheritedTheme.capture(from: context, to: navigator.context);
    final route = RawDialogRoute<_ResourceSelection>(
      barrierDismissible: true,
      barrierColor: Colors.transparent,
      barrierLabel: '关闭资源筛选',
      transitionDuration: Duration.zero,
      pageBuilder: (context, animation, secondaryAnimation) => themes.wrap(
        LayoutBuilder(
          builder: (context, constraints) {
            final media = MediaQuery.of(context);
            final availableWidth =
                constraints.maxWidth - media.padding.horizontal;
            final availableHeight =
                constraints.maxHeight -
                media.padding.vertical -
                media.viewInsets.bottom;
            final popupWidth = math.min(
              320.0,
              math.max(0.0, availableWidth - 16),
            );
            final popupHeight = math.min(
              400.0,
              math.max(0.0, availableHeight - 16),
            );
            final minLeft = media.padding.left + 8;
            final minTop = media.padding.top + 8;
            final left = anchor.left.clamp(
              minLeft,
              math.max(
                minLeft,
                media.padding.left + availableWidth - popupWidth - 8,
              ),
            );
            final top = anchor.bottom.clamp(
              minTop,
              math.max(
                minTop,
                media.padding.top + availableHeight - popupHeight - 8,
              ),
            );
            return Stack(
              children: [
                Positioned(
                  left: left.toDouble(),
                  top: top.toDouble(),
                  width: popupWidth,
                  height: popupHeight,
                  child: _ResourceFilterPopup(
                    resources: resources,
                    value: value,
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
    final selection = await navigator.push(route);
    // Update the task view only after the popup is removed from the overlay.
    await route.completed;
    if (context.mounted && selection != null) onChanged?.call(selection.value);
  }

  @override
  Widget build(BuildContext context) {
    final colors = LensColors.of(context);
    final selectedLabel = value == null
        ? '全部资源'
        : value!.isEmpty
        ? '未分配'
        : value!;
    return SizedBox(
      width: width,
      child: Tooltip(
        message: '筛选$label：$selectedLabel',
        child: Semantics(
          button: true,
          label: '筛选$label：$selectedLabel',
          child: InkWell(
            onTap: onChanged == null ? null : () => _showFilter(context),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 5),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      label,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        color: value == null ? colors.text : colors.primary,
                      ),
                    ),
                  ),
                  Icon(
                    value == null
                        ? Icons.filter_alt_outlined
                        : Icons.filter_alt,
                    size: 14,
                    color: value == null ? colors.muted : colors.primary,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _ResourceSelection {
  const _ResourceSelection(this.value);
  final String? value;
}

class _ResourceFilterPopup extends StatefulWidget {
  const _ResourceFilterPopup({required this.resources, required this.value});
  final List<String> resources;
  final String? value;

  @override
  State<_ResourceFilterPopup> createState() => _ResourceFilterPopupState();
}

class _ResourceFilterPopupState extends State<_ResourceFilterPopup> {
  final controller = TextEditingController();
  final scrollController = ScrollController();
  late final names = widget.resources
      .map((name) => name.toLowerCase())
      .toList();
  late List<String> visibleResources = widget.resources;

  @override
  void dispose() {
    controller.dispose();
    scrollController.dispose();
    super.dispose();
  }

  void search(String value) {
    final query = value.trim().toLowerCase();
    setState(() {
      visibleResources = query.isEmpty
          ? widget.resources
          : [
              for (var i = 0; i < names.length; i++)
                if (names[i].contains(query)) widget.resources[i],
            ];
    });
    if (scrollController.hasClients) scrollController.jumpTo(0);
  }

  Widget option(String label, String? value) {
    final colors = LensColors.of(context);
    final selected = widget.value == value;
    return Semantics(
      selected: selected,
      child: InkWell(
        onTap: () => Navigator.pop(context, _ResourceSelection(value)),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Row(
            children: [
              SizedBox(
                width: 24,
                child: selected
                    ? Icon(Icons.check_rounded, size: 16, color: colors.primary)
                    : null,
              ),
              Expanded(
                child: Text(
                  label,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12,
                    color: selected ? colors.primary : colors.text,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = LensColors.of(context);
    return Shortcuts(
      shortcuts: const {
        SingleActivator(LogicalKeyboardKey.escape): DismissIntent(),
      },
      child: Actions(
        actions: {
          DismissIntent: CallbackAction<DismissIntent>(
            onInvoke: (_) {
              Navigator.pop(context);
              return null;
            },
          ),
        },
        child: Material(
          color: colors.surface,
          elevation: 6,
          borderRadius: BorderRadius.circular(10),
          clipBehavior: Clip.antiAlias,
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 8, 4, 0),
                child: Row(
                  children: [
                    const Expanded(
                      child: Text('筛选资源', style: TextStyle(fontSize: 13)),
                    ),
                    IconButton(
                      tooltip: '关闭资源筛选',
                      onPressed: () => Navigator.pop(context),
                      icon: const Icon(Icons.close_rounded, size: 18),
                      visualDensity: VisualDensity.compact,
                    ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 4, 12, 8),
                child: TextField(
                  controller: controller,
                  autofocus: true,
                  style: const TextStyle(fontSize: 12),
                  decoration: InputDecoration(
                    hintText: '搜索资源名称',
                    prefixIcon: const Icon(Icons.search_rounded, size: 17),
                    suffixIcon: controller.text.isEmpty
                        ? null
                        : IconButton(
                            tooltip: '清空资源搜索',
                            onPressed: () {
                              controller.clear();
                              search('');
                            },
                            icon: const Icon(Icons.close_rounded, size: 16),
                          ),
                  ),
                  onChanged: search,
                ),
              ),
              SizedBox(height: 36, child: option('全部资源', null)),
              SizedBox(height: 36, child: option('未分配', '')),
              const Divider(height: 1),
              Expanded(
                child: visibleResources.isEmpty
                    ? Center(
                        child: Text(
                          '没有匹配的资源',
                          style: TextStyle(fontSize: 12, color: colors.muted),
                        ),
                      )
                    : Scrollbar(
                        controller: scrollController,
                        child: ListView.builder(
                          controller: scrollController,
                          padding: const EdgeInsets.symmetric(vertical: 4),
                          itemExtent: 36,
                          scrollCacheExtent: const ScrollCacheExtent.pixels(0),
                          itemCount: visibleResources.length,
                          itemBuilder: (context, index) => option(
                            visibleResources[index],
                            visibleResources[index],
                          ),
                        ),
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
