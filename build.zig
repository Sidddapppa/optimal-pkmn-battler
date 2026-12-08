const std = @import("std");
const ziex = @import("ziex");

pub fn build(b: *std.Build) !void {
    const generation = b.option([]const u8, "generation", "Specify which generation") orelse "gen1";

    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});

    // --- External Dependencies ---
    const pkmn_dep = b.dependency("pkmn", .{
        .showdown = false,
        .log = false,
        .chance = true,
        .calc = true,
    });
    const pkmn_mod = pkmn_dep.module("pkmn");

    const zigraph_dep = b.dependency("zigraph", .{
        .target = target,
        .optimize = optimize,
    });
    const zigraph_mod = zigraph_dep.module("zigraph");

    // --- Embedded @pkmn/sim via QuickJS-NG ---
    const quickjs_dep = b.dependency("quickjs_ng", .{});
    const pkmn_sim_mod = b.addModule("pkmn_sim", .{
        .root_source_file = b.path("src/sim/sim.zig"),
        .target = target,
        .optimize = optimize,
        .link_libc = true,
    });
    pkmn_sim_mod.addIncludePath(quickjs_dep.path("."));
    pkmn_sim_mod.addIncludePath(b.path("src/sim"));
    const qjs_c_flags = &[_][]const u8{
        "-std=gnu11",
        "-D_GNU_SOURCE",
        "-DQUICKJS_NG_BUILD",
        "-funsigned-char",
        "-Wno-implicit-fallthrough",
        "-Wno-sign-compare",
        "-Wno-missing-field-initializers",
        "-Wno-unused-parameter",
        "-Wno-unused-but-set-variable",
        "-Wno-unused-result",
    };
    pkmn_sim_mod.addCSourceFiles(.{
        .root = quickjs_dep.path("."),
        .files = &.{
            "dtoa.c",
            "libregexp.c",
            "libunicode.c",
            "quickjs.c",
        },
        .flags = qjs_c_flags,
    });
    pkmn_sim_mod.addCSourceFile(.{
        .file = b.path("src/sim/qjs_shim.c"),
        .flags = qjs_c_flags,
    });

    // --- Core Battler Modules ---
    const tree_source = b.fmt("src/{s}/tree/builder.zig", .{generation});
    const builder_mod = b.createModule(.{
        .root_source_file = b.path(tree_source),
        .target = target,
        .optimize = optimize,
        .imports = &.{
            .{ .name = "pkmn", .module = pkmn_mod },
        },
    });

    const import_source = b.fmt("src/{s}/import.zig", .{generation});
    const battler_import_mod = b.createModule(.{
        .root_source_file = b.path(import_source),
        .target = target,
        .optimize = optimize,
        .imports = &.{
            .{ .name = "pkmn", .module = pkmn_mod },
        },
    });

    const graph_source = b.fmt("src/{s}/graph.zig", .{generation});
    const battler_graph_mod = b.createModule(.{
        .root_source_file = b.path(graph_source),
        .target = target,
        .optimize = optimize,
        .imports = &.{
            .{ .name = "pkmn", .module = pkmn_mod },
            .{ .name = "builder", .module = builder_mod },
            .{ .name = "battler_import", .module = battler_import_mod },
            .{ .name = "zigraph", .module = zigraph_mod },
        },
    });

    const state_source = b.fmt("src/{s}/state.zig", .{generation});
    const battler_state_mod = b.createModule(.{
        .root_source_file = b.path(state_source),
        .target = target,
        .optimize = optimize,
        .imports = &.{
            .{ .name = "pkmn", .module = pkmn_mod },
            .{ .name = "builder", .module = builder_mod },
            .{ .name = "battler_import", .module = battler_import_mod },
            .{ .name = "battler_graph", .module = battler_graph_mod },
        },
    });

    // --- Ziex Native Web Server Executable ---
    const web_exe = b.addExecutable(.{
        .name = "optimal_pkmn_battler",
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/web/main.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{
                .{ .name = "pkmn", .module = pkmn_mod },
                .{ .name = "pkmn_sim", .module = pkmn_sim_mod },
                .{ .name = "builder", .module = builder_mod },
                .{ .name = "battler_import", .module = battler_import_mod },
                .{ .name = "battler_graph", .module = battler_graph_mod },
                .{ .name = "battler_state", .module = battler_state_mod },
            },
        }),
    });

    _ = try ziex.init(b, web_exe, .{
        .app = .{
            .path = b.path("src/web"),
            .client = .disabled,
        },
    });

    // --- Existing Interactive Battler Test Runner (`zig build test`) ---
    const tests_name = b.fmt("{s}_tests", .{generation});
    const tests_source = b.fmt("src/{s}/tests.zig", .{generation});
    const tests_exe = b.addExecutable(.{
        .name = tests_name,
        .root_module = b.createModule(.{
            .root_source_file = b.path(tests_source),
            .optimize = .debug,
            .target = target,
            .imports = &.{
                .{ .name = "pkmn", .module = pkmn_mod },
                .{ .name = "pkmn_sim", .module = pkmn_sim_mod },
                .{ .name = "builder", .module = builder_mod },
            },
        }),
    });
    b.installArtifact(tests_exe);

    const tests_step = b.step("test", "Run tests.zig");
    const run_tests = b.addRunArtifact(tests_exe);
    run_tests.has_side_effects = true;
    tests_step.dependOn(&run_tests.step);

    // --- Non-interactive Unit Tests (`zig build unit-test`) ---
    const import_unit_tests = b.addTest(.{
        .root_module = battler_import_mod,
    });
    const graph_unit_tests = b.addTest(.{
        .root_module = battler_graph_mod,
    });
    const sim_unit_tests = b.addTest(.{
        .root_module = pkmn_sim_mod,
    });
    const sim_test_step = b.step("sim-test", "Run embedded @pkmn/sim QuickJS unit tests");
    sim_test_step.dependOn(&b.addRunArtifact(sim_unit_tests).step);

    const unit_test_step = b.step("unit-test", "Run unit tests for import, SVG graph, and embedded @pkmn/sim");
    unit_test_step.dependOn(&b.addRunArtifact(import_unit_tests).step);
    unit_test_step.dependOn(&b.addRunArtifact(graph_unit_tests).step);
    unit_test_step.dependOn(&b.addRunArtifact(sim_unit_tests).step);
}
