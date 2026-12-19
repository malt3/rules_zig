"""Foreign dependencies whose default outputs differ from their runtime files."""

load("@rules_cc//cc/common:cc_info.bzl", "CcInfo")
load("@rules_runfiles_group//runfiles_group:describe.bzl", "describe")

def _links(ctx, src):
    return ctx.runfiles(
        symlinks = {ctx.label.name: src},
        root_symlinks = {"root-" + ctx.label.name: src},
    )

def _fixture_impl(ctx):
    output = ctx.actions.declare_file(ctx.label.name + ".out")
    ctx.actions.write(output, "default output")
    return [
        CcInfo(),
        DefaultInfo(
            files = depset([output]),
            runfiles = _links(ctx, ctx.file.src).merge(ctx.runfiles(files = ctx.files.data)),
        ),
    ]

def _describe(_target, ctx):
    return describe.node(
        add = [describe.entry(name = ctx.label, content = _links(ctx, ctx.rule.attr.src.files.to_list()[0]))],
        merge_from = [describe.merge_from("data", fallback = "synthesize")],
    )

fixture_describer = describe.make_describer_rule(describe = _describe)

_ATTRS = {"data": attr.label_list(allow_files = True), "src": attr.label(allow_single_file = True, mandatory = True)}

opaque = rule(implementation = _fixture_impl, attrs = _ATTRS)

described = rule(
    implementation = _fixture_impl,
    attrs = _ATTRS | {
        "_aspect_rule_hints": attr.label_list(default = [Label(":describer")]),
        "_runfiles_group_attrs": attr.string_list(default = ["data"]),
    },
)

def _foreign_binary_impl(ctx):
    executable = ctx.actions.declare_file(ctx.label.name)
    ctx.actions.write(executable, "#!/bin/sh\nexit 0\n", is_executable = True)
    return [DefaultInfo(executable = executable)]

foreign_binary = rule(implementation = _foreign_binary_impl, executable = True)
