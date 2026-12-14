/// Shared logic for Monitor Lite.
///
/// Every device writes its own small files into one Syncthing-shared folder:
///   devices/<id>/now.json              latest readings, overwritten each cycle
///   devices/<id>/history/...           detail per hour, hourly and daily summaries
///   devices/<id>/log.txt               the app's own log (kept small)
/// Nothing else moves data between devices. See lite/FORMAT.md.
library;

export 'src/report.dart';
export 'src/topology.dart';
export 'src/status.dart';
export 'src/folder.dart';
export 'src/version.dart';
export 'src/update.dart';
export 'src/format.dart';
export 'src/history.dart';
export 'src/patterns.dart';
export 'src/crates.dart';
export 'src/gaps.dart';
export 'src/model.dart';
export 'src/project.dart';
export 'src/events.dart';
export 'src/integrity.dart';
export 'src/unusual.dart';
export 'src/timeline.dart';
export 'src/rules.dart';
export 'src/rule_eval.dart';
export 'src/notify.dart';
export 'src/suggest.dart';
export 'src/library.dart';
export 'src/compat.dart';
export 'src/constraints.dart';
export 'src/bom.dart';
export 'src/past.dart';
export 'src/products.dart';
export 'src/config.dart';
export 'src/control.dart';
export 'src/glance.dart';
export 'src/fetch.dart';
export 'src/ai.dart';
export 'src/discover.dart';
export 'src/photos.dart';
export 'src/panelart/panelart.dart' show PanelSpec, Panel, Feature, renderPanel, renderAuto, panelWidthsMm, renderSpecFile, writePanel, rackWidthMm, unitMm, ramps, ledColours, partKinds;
export 'src/room.dart';
export 'src/unplaced.dart';
export 'src/room_view.dart';
export 'src/store.dart';
export 'src/shape.dart';
export 'src/solids.dart';
export 'src/cables.dart';
export 'src/cable_inventory.dart';
export 'src/lighting.dart';
export 'src/shape_svg.dart';
export 'src/remote.dart';
export 'src/panelart/font.dart' show PixelFont, font3x5, font5x7;
export 'src/panelart/palette.dart' show ramps, ledColours;
export 'src/object_rules.dart';
export 'src/model_standard.dart';
export 'src/modeling/kit.dart' show proudOf, stdParts, StdPart, Solid, partFor, footprint, rackUnit, rackEarHoles, colourOf, MeshBuilder;
export 'src/modeling/spec.dart';
export 'src/modeling/build.dart';
export 'src/modeling/make.dart';
export 'src/modeling/llm.dart';
