const std = @import("std");
const pkmn = @import("pkmn");
const builder = @import("builder");
const tools = builder.tools;
const import_mod = @import("battler_import");
const zigraph = @import("zigraph");

pub const RenderResult = struct {
    svg: []const u8,
    node_count: usize,
    max_depth: usize,
};

const NodeMeta = struct {
    score: i32,
    result_type: pkmn.Result.Type,
    player_species: pkmn.gen1.Species,
    player_hp: u16,
    enemy_species: pkmn.gen1.Species,
    enemy_hp: u16,
    player_choice: []const u8,
    enemy_choice: []const u8,
};

threadlocal var active_meta: []const NodeMeta = &.{};

/// Render a `DecisionNode` tree into an inline `<svg>` string using `zigraph`.
/// The returned `svg` slice is allocated from `out_alloc`.
pub fn renderDecisionTreeSvg(
    root: *const builder.DecisionNode,
    out_alloc: std.mem.Allocator,
) !RenderResult {
    var scratch = std.heap.ArenaAllocator.init(out_alloc);
    defer scratch.deinit();
    const alloc = scratch.allocator();

    var graph = zigraph.Graph.init(alloc);
    defer graph.deinit();

    var meta_list: std.ArrayList(NodeMeta) = .empty;
    var max_depth: usize = 0;

    _ = try populateGraph(root, 0, &graph, &meta_list, &max_depth, alloc);

    var ir = try zigraph.layout(&graph, alloc, .{
        .positioning = .brandes_kopf,
        .routing = .spline,
        .node_spacing = 4,
        .level_spacing = 4,
    });
    defer ir.deinit();

    active_meta = meta_list.items;
    defer active_meta = &.{};

    const raw_svg = try zigraph.svg.render(&ir, alloc, .{
        .char_width = 10,
        .line_height = 24,
        .padding = 32,
        .edge_width = 2,
        .arrow_size = 8,
        .stitch_splines = true,
        .show_dummy_nodes = false,
        .node_style_fn = &battleNodeStyle,
        .edge_style_fn = &battleEdgeStyle,
        .edge_label_style_fn = &battleEdgeLabelStyle,
        .global_style =
        \\<style>
        \\  svg { background: #1e1e1e; font-family: Inter, system-ui, Roboto, sans-serif; }
        \\  svg > rect[fill="white"] { fill: #1e1e1e; }
        \\  .battle-node { cursor: pointer; }
        \\  .battle-node:hover rect { stroke: #ffffff; stroke-width: 3; }
        \\</style>
        ,
    });

    // Strip leading <?xml ...?> prolog for clean inline HTML5 embedding
    const svg_start = std.mem.indexOf(u8, raw_svg, "<svg") orelse 0;
    const inline_svg = raw_svg[svg_start..];

    return .{
        .svg = try out_alloc.dupe(u8, inline_svg),
        .node_count = meta_list.items.len,
        .max_depth = max_depth,
    };
}

fn populateGraph(
    node: *const builder.DecisionNode,
    depth: usize,
    graph: *zigraph.Graph,
    meta_list: *std.ArrayList(NodeMeta),
    max_depth: *usize,
    alloc: std.mem.Allocator,
) !usize {
    if (depth > max_depth.*) max_depth.* = depth;

    const curr_id = meta_list.items.len;
    const p1_stored = node.battle.side(.P1).stored();
    const p2_stored = node.battle.side(.P2).stored();

    const player_choice = tools.fetch_choice(node, 0);
    const enemy_choice = tools.fetch_choice(node, 1);

    try meta_list.append(alloc, .{
        .score = @intFromFloat(node.score),
        .result_type = node.result.type,
        .player_species = p1_stored.species,
        .player_hp = p1_stored.hp,
        .enemy_species = p2_stored.species,
        .enemy_hp = p2_stored.hp,
        .player_choice = player_choice,
        .enemy_choice = enemy_choice,
    });

    const label = try std.fmt.allocPrint(alloc, "{s} vs {s}", .{
        @tagName(p1_stored.species),
        @tagName(p2_stored.species),
    });

    // 26 * 10 = 260px wide, 5 * 24 = 120px tall
    try graph.addNode(curr_id, zigraph.NodeOptions{
        .label = label,
        .width = 26,
        .height = 5,
    });

    for (node.transitions.items) |child| {
        const child_id = try populateGraph(child, depth + 1, graph, meta_list, max_depth, alloc);
        const child_meta = meta_list.items[child_id];
        const edge_label = try std.fmt.allocPrint(alloc, "P: {s} | E: {s}", .{
            child_meta.player_choice,
            child_meta.enemy_choice,
        });
        try graph.addDiEdgeLabeled(curr_id, child_id, edge_label);
    }

    return curr_id;
}

fn battleNodeStyle(ctx: zigraph.NodeStyleContext) zigraph.NodeStyle {
    if (ctx.node_id >= active_meta.len) {
        return zigraph.shapes.rounded_rectangle(ctx);
    }
    const meta = active_meta[ctx.node_id];
    const w = ctx.width;
    const h = ctx.height;
    const cx = w / 2;

    // Color semantics matching DecisionGraph.svelte (fixed for string/enum Result.Type):
    // - #ADD8E6 (light blue): battle ended (Win / Lose / Tie / Error)
    // - #FF0000 (red): active lead fainted (HP == 0)
    // - #00FF00 (green): ongoing battle node
    const fill: []const u8 = if (meta.result_type != .None)
        "#ADD8E6"
    else if (meta.player_hp == 0 or meta.enemy_hp == 0)
        "#FF6B6B"
    else
        "#90EE90";

    const stroke: []const u8 = if (meta.result_type != .None)
        "#2563EB"
    else if (meta.player_hp == 0 or meta.enemy_hp == 0)
        "#991B1B"
    else
        "#15803D";

    var p_buf: [64]u8 = undefined;
    var e_buf: [64]u8 = undefined;
    const p_sprite = import_mod.spritePathForSpecies(meta.player_species, &p_buf);
    const e_sprite = import_mod.spritePathForSpecies(meta.enemy_species, &e_buf);
    const p_name = @tagName(meta.player_species);
    const e_name = @tagName(meta.enemy_species);
    const result_tag = @tagName(meta.result_type);

    const sprite_size: usize = 52;
    const right_sprite_x: usize = if (w > sprite_size + 8) w - sprite_size - 8 else w / 2;

    const status_line = if (meta.result_type != .None)
        std.fmt.allocPrint(
            ctx.arena,
            "<text x=\"{d}\" y=\"110\" text-anchor=\"middle\" font-size=\"11\" font-weight=\"700\" fill=\"#1e3a8a\" stroke=\"none\">{s}</text>",
            .{ cx, result_tag },
        ) catch ""
    else
        "";

    const shape = std.fmt.allocPrint(ctx.arena,
        \\<title>{s} ({d} HP) vs {s} ({d} HP) | Score: {d} | Result: {s}</title>
        \\<rect x="0" y="0" width="{d}" height="{d}" rx="8" ry="8" stroke-width="2" />
        \\<image href="{s}" x="8" y="10" width="{d}" height="{d}" />
        \\<image href="{s}" x="{d}" y="10" width="{d}" height="{d}" />
        \\<text x="{d}" y="26" text-anchor="middle" font-size="13" font-weight="700" fill="#111111" stroke="none">{s} ({d})</text>
        \\<text x="{d}" y="44" text-anchor="middle" font-size="11" fill="#333333" stroke="none">vs</text>
        \\<text x="{d}" y="62" text-anchor="middle" font-size="13" font-weight="700" fill="#111111" stroke="none">{s} ({d})</text>
        \\<text x="{d}" y="92" text-anchor="middle" font-size="13" font-weight="700" fill="#111111" stroke="none">Score: {d}</text>
        \\{s}
    , .{
        p_name, meta.player_hp, e_name, meta.enemy_hp, meta.score, result_tag,
        w, h,
        p_sprite, sprite_size, sprite_size,
        e_sprite, right_sprite_x, sprite_size, sprite_size,
        cx, p_name, meta.player_hp,
        cx,
        cx, e_name, meta.enemy_hp,
        cx, meta.score,
        status_line,
    }) catch "";

    return .{
        .shape_svg = shape,
        .fill = fill,
        .stroke = stroke,
        .extra_attrs = "class=\"battle-node\"",
    };
}

fn battleEdgeStyle(ctx: zigraph.EdgeStyleContext) zigraph.EdgeStyle {
    return .{
        .stroke = "#94a3b8",
        .marker_end = if (ctx.directed) .arrow else .none,
    };
}

fn battleEdgeLabelStyle(_: zigraph.EdgeStyleContext) zigraph.EdgeLabelStyle {
    return .{
        .color = "#f87171",
        .font_family = "Inter, system-ui, Roboto, sans-serif",
        .font_size = 12,
        .position = 50,
    };
}

test "renderDecisionTreeSvg produces inline SVG with sprites, scores, and move edges" {
    const alloc = std.testing.allocator;

    var battle = tools.init_battle(&.{
        .{ .species = .Articuno, .moves = &.{ .IceBeam, .Growl } },
    }, &.{
        .{ .species = .Jynx, .moves = &.{ .AuroraBeam, .Peck } },
    });

    var chance = pkmn.gen1.Chance(pkmn.Rational(u128)){ .probability = .{} };
    var calc = pkmn.gen1.Calc{};
    const options = pkmn.battle.options(pkmn.protocol.NULL, &chance, &calc);
    const result = try battle.update(pkmn.Choice{}, pkmn.Choice{}, &options);

    const root = try alloc.create(builder.DecisionNode);
    root.* = .{
        .battle = battle,
        .team = .{ .Lead, .Empty, .Empty, .Empty, .Empty, .Empty },
        .result = result,
        .score = 42,
        .transitions = .empty,
    };
    defer builder.free_tree(root, alloc);

    const child = try alloc.create(builder.DecisionNode);
    child.* = .{
        .prev_node = root,
        .battle = battle,
        .team = .{ .Lead, .Empty, .Empty, .Empty, .Empty, .Empty },
        .result = result,
        .score = 100,
        .choices = .{ .{ .type = .Move, .data = 1 }, .{ .type = .Move, .data = 1 } },
        .transitions = .empty,
    };
    try root.transitions.append(alloc, child);

    const rendered = try renderDecisionTreeSvg(root, alloc);
    defer alloc.free(rendered.svg);

    try std.testing.expectEqual(@as(usize, 2), rendered.node_count);
    try std.testing.expectEqual(@as(usize, 1), rendered.max_depth);
    try std.testing.expect(std.mem.startsWith(u8, rendered.svg, "<svg"));
    try std.testing.expect(std.mem.indexOf(u8, rendered.svg, "/sprites/gen1/articuno.PNG") != null);
    try std.testing.expect(std.mem.indexOf(u8, rendered.svg, "/sprites/gen1/jynx.PNG") != null);
    try std.testing.expect(std.mem.indexOf(u8, rendered.svg, "Score: 42") != null);
    try std.testing.expect(std.mem.indexOf(u8, rendered.svg, "P: IceBeam | E: AuroraBeam") != null);
}
