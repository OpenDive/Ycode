#!/bin/sh
# amplification.sh: Metal vertex amplification ([[amplification_id]],
# [[amplification_count]]; the forms visionOS 27.2's render pipelines send),
# each as a small AIR module of ours (LLVM 18 text, assembled with
# llvm-as-18), translated and validated:
#  1. a vertex function that reads both with uint type, indexes a buffer
#     with the id and writes it as render_target_array_index:
#     amplification_count is specialization constant 5 (default 1),
#     amplification_id is ViewIndex, and the reflection names the ID;
#  2. amplification_count as ushort (16-bit);
#  3. a fragment function that reads both;
#  4. the specialization constant set to 2 (spirv-opt) still validates;
#  5. without amplification nothing changes: no SpecId 5, no MultiView,
#     no amplification_count_spec_id (the iOS and visionOS 27.0 forms).
# Usage: amplification.sh YCODE_AIRC WORK_DIR
set -eu
AIRC=$1; WORK=$2
mkdir -p "$WORK"
LLVM_AS=${LLVM_AS:-llvm-as-18}
HEAD='target datalayout = "e-p:64:64:64-i1:8:8-i8:8:8-i16:16:16-i32:32:32-i64:64:64-f32:32:32-f64:64:64-v16:16:16-v24:32:32-v32:32:32-v48:64:64-v64:64:64-v96:128:128-v128:128:128-v192:256:256-v256:256:256-v512:512:512-v1024:1024:1024-n8:16:32"
target triple = "air64-apple-ios13.0.0-simulator"'
pass=0; fail=0
check() {  # DESCRIPTION COMMAND...
    d=$1; shift
    if "$@" >/dev/null 2>&1; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $d"; fi
}
spv() {  # NAME BC FUNCTION [extra translate options]: translate and validate
    n=$1; bc=$2; f=$3; shift 3
    "$AIRC" translate "$bc" -f "$f" -o "$WORK/$n.spv" -r "$WORK/$n.json" -S "$WORK/$n.spvasm" "$@" &&
        spirv-val --target-env vulkan1.3 "$WORK/$n.spv"
}

# 1-3. Vertex and fragment functions with amplification arguments.
cat > "$WORK/amp.ll" <<IR
$HEAD
%struct.V = type { <4 x float>, i32, <2 x float> }
define %struct.V @amp_vs(i32 %vid, i32 %ampId, i32 %ampCount, ptr addrspace(2) %views) {
  %p = getelementptr <4 x float>, ptr addrspace(2) %views, i32 %ampId
  %view = load <4 x float>, ptr addrspace(2) %p, align 16
  %fv = uitofp i32 %vid to float
  %fc = uitofp i32 %ampCount to float
  %fi = uitofp i32 %ampId to float
  %a = insertelement <4 x float> <float 0.0, float 0.0, float 0.0, float 1.0>, float %fv, i32 0
  %b = insertelement <4 x float> %a, float %fc, i32 1
  %pos = fadd <4 x float> %b, %view
  %u0 = insertelement <2 x float> zeroinitializer, float %fc, i32 0
  %u1 = insertelement <2 x float> %u0, float %fi, i32 1
  %r0 = insertvalue %struct.V undef, <4 x float> %pos, 0
  %r1 = insertvalue %struct.V %r0, i32 %ampId, 1
  %r2 = insertvalue %struct.V %r1, <2 x float> %u1, 2
  ret %struct.V %r2
}
define <4 x float> @amp_vs16(i32 %vid, i16 %ampCount) {
  %fv = uitofp i32 %vid to float
  %fc = uitofp i16 %ampCount to float
  %a = insertelement <4 x float> <float 0.0, float 0.0, float 0.0, float 1.0>, float %fv, i32 0
  %b = insertelement <4 x float> %a, float %fc, i32 1
  ret <4 x float> %b
}
define <4 x float> @amp_fs(<4 x float> %pos, i32 %layer, <2 x float> %uv, i32 %ampId, i32 %ampCount) {
  %fi = uitofp i32 %ampId to float
  %fc = uitofp i32 %ampCount to float
  %u = extractelement <2 x float> %uv, i32 0
  %a = insertelement <4 x float> zeroinitializer, float %u, i32 0
  %b = insertelement <4 x float> %a, float %fi, i32 2
  %c = insertelement <4 x float> %b, float %fc, i32 3
  ret <4 x float> %c
}
define <4 x float> @plain_vs(i32 %vid, i32 %iid) {
  %fv = uitofp i32 %vid to float
  %fi = uitofp i32 %iid to float
  %a = insertelement <4 x float> <float 0.0, float 0.0, float 0.0, float 1.0>, float %fv, i32 0
  %b = insertelement <4 x float> %a, float %fi, i32 1
  ret <4 x float> %b
}
!air.vertex = !{!0, !10, !30}
!air.fragment = !{!20}
!0 = !{ptr @amp_vs, !1, !5}
!1 = !{!2, !3, !4}
!2 = !{!"air.position", !"air.arg_type_name", !"float4", !"air.arg_name", !"pos"}
!3 = !{!"air.render_target_array_index", !"air.arg_type_name", !"uint", !"air.arg_name", !"layer"}
!4 = !{!"air.vertex_output", !"generated(2uvDv2_f)", !"air.arg_type_name", !"float2", !"air.arg_name", !"uv"}
!5 = !{!6, !7, !8, !9}
!6 = !{i32 0, !"air.vertex_id", !"air.arg_type_name", !"uint", !"air.arg_name", !"vid"}
!7 = !{i32 1, !"air.amplification_id", !"air.arg_type_name", !"uint", !"air.arg_name", !"ampId"}
!8 = !{i32 2, !"air.amplification_count", !"air.arg_type_name", !"uint", !"air.arg_name", !"ampCount"}
!9 = !{i32 3, !"air.buffer", !"air.location_index", i32 0, i32 1, !"air.read", !"air.address_space", i32 2, !"air.arg_type_size", i32 16, !"air.arg_type_align_size", i32 16, !"air.arg_type_name", !"float4", !"air.arg_name", !"views"}
!10 = !{ptr @amp_vs16, !11, !13}
!11 = !{!12}
!12 = !{!"air.position", !"air.arg_type_name", !"float4", !"air.arg_name", !"pos"}
!13 = !{!6, !14}
!14 = !{i32 1, !"air.amplification_count", !"air.arg_type_name", !"ushort", !"air.arg_name", !"ampCount"}
!20 = !{ptr @amp_fs, !21, !23}
!21 = !{!22}
!22 = !{!"air.render_target", i32 0, i32 0, !"air.arg_type_name", !"float4", !"air.arg_name", !"color"}
!23 = !{!24, !25, !26, !27, !28}
!24 = !{i32 0, !"air.position", !"air.center", !"air.no_perspective", !"air.arg_type_name", !"float4", !"air.arg_name", !"pos"}
!25 = !{i32 1, !"air.render_target_array_index", !"air.arg_type_name", !"uint", !"air.arg_name", !"layer"}
!26 = !{i32 2, !"air.fragment_input", !"generated(2uvDv2_f)", !"air.center", !"air.perspective", !"air.arg_type_name", !"float2", !"air.arg_name", !"uv"}
!27 = !{i32 3, !"air.amplification_id", !"air.arg_type_name", !"uint", !"air.arg_name", !"ampId"}
!28 = !{i32 4, !"air.amplification_count", !"air.arg_type_name", !"uint", !"air.arg_name", !"ampCount"}
!30 = !{ptr @plain_vs, !11, !31}
!31 = !{!6, !32}
!32 = !{i32 1, !"air.instance_id", !"air.arg_type_name", !"uint", !"air.arg_name", !"iid"}
IR
"$LLVM_AS" "$WORK/amp.ll" -o "$WORK/amp.bc"

check "amp_vs: translates and validates" spv amp_vs "$WORK/amp.bc" amp_vs
check "amp_vs: amplification_count is specialization constant 5" grep -q "OpDecorate .* SpecId 5\$" "$WORK/amp_vs.spvasm"
check "amp_vs: its default is 1" grep -q "= OpSpecConstant %[0-9a-z_]* 1\$" "$WORK/amp_vs.spvasm"
check "amp_vs: amplification_id reads ViewIndex" grep -q "BuiltIn ViewIndex" "$WORK/amp_vs.spvasm"
check "amp_vs: writes Layer" grep -q "BuiltIn Layer" "$WORK/amp_vs.spvasm"
check "amp_vs: reflection names the specialization ID" grep -q '"amplification_count_spec_id": *5' "$WORK/amp_vs.json"
check "amp_vs: reflection lists both built-ins" sh -c "grep -q '\"amplification_count\"' '$WORK/amp_vs.json' && grep -q '\"amplification_id\"' '$WORK/amp_vs.json'"

check "amp_vs16: ushort count translates and validates" spv amp_vs16 "$WORK/amp.bc" amp_vs16
check "amp_vs16: narrowed to 16 bits" grep -q "= OpUConvert " "$WORK/amp_vs16.spvasm"
check "amp_vs16: no ViewIndex when the id is not read" sh -c "! grep -q 'BuiltIn ViewIndex' '$WORK/amp_vs16.spvasm'"

check "amp_fs: translates and validates (linked to amp_vs)" spv amp_fs "$WORK/amp.bc" amp_fs --link-vertex "$WORK/amp.bc:amp_vs"
check "amp_fs: amplification_count is specialization constant 5" grep -q "OpDecorate .* SpecId 5\$" "$WORK/amp_fs.spvasm"
check "amp_fs: amplification_id reads ViewIndex" grep -q "BuiltIn ViewIndex" "$WORK/amp_fs.spvasm"

# 4. A host that renders two views sets the constant: still valid SPIR-V.
check "amp_vs: count 2 frozen with spirv-opt validates" sh -c \
    "spirv-opt --set-spec-const-default-value '5:2' --freeze-spec-const '$WORK/amp_vs.spv' -o '$WORK/amp_vs2.spv' && spirv-val --target-env vulkan1.3 '$WORK/amp_vs2.spv' && spirv-dis '$WORK/amp_vs2.spv' | grep -q 'OpConstant %uint 2\$'"

# 5. No amplification: unchanged output.
check "plain_vs: translates and validates" spv plain_vs "$WORK/amp.bc" plain_vs
check "plain_vs: no SpecId 5" sh -c "! grep -q 'SpecId 5\$' '$WORK/plain_vs.spvasm'"
check "plain_vs: no MultiView capability" sh -c "! grep -q 'OpCapability MultiView' '$WORK/plain_vs.spvasm'"
check "plain_vs: no amplification reflection" sh -c "! grep -q amplification '$WORK/plain_vs.json'"

echo "amplification: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
