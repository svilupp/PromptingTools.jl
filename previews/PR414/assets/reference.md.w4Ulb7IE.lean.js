import { _ as _export_sfc, o as openBlock, c as createElementBlock, a5 as createStaticVNode, j as createBaseVNode, a as createTextVNode, t as toDisplayString } from "./chunks/framework.B3P96fBS.js";
const __pageData = JSON.parse('{"title":"Reference","description":"","frontmatter":{"outline":"deep"},"headers":[],"relativePath":"reference.md","filePath":"reference.md","lastUpdated":null}');
const _sfc_main = { name: "reference.md" };
const _hoisted_1 = { style: { "border-width": "1px", "border-style": "solid", "border-color": "black", "padding": "1em", "border-radius": "25px" } };
const _hoisted_2 = { style: { "border-width": "1px", "border-style": "solid", "border-color": "black", "padding": "1em", "border-radius": "25px" } };
const _hoisted_3 = { style: { "border-width": "1px", "border-style": "solid", "border-color": "black", "padding": "1em", "border-radius": "25px" } };
const _hoisted_4 = { style: { "border-width": "1px", "border-style": "solid", "border-color": "black", "padding": "1em", "border-radius": "25px" } };
const _hoisted_5 = { style: { "border-width": "1px", "border-style": "solid", "border-color": "black", "padding": "1em", "border-radius": "25px" } };
const _hoisted_6 = { style: { "border-width": "1px", "border-style": "solid", "border-color": "black", "padding": "1em", "border-radius": "25px" } };
const _hoisted_7 = { style: { "border-width": "1px", "border-style": "solid", "border-color": "black", "padding": "1em", "border-radius": "25px" } };
const _hoisted_8 = { style: { "border-width": "1px", "border-style": "solid", "border-color": "black", "padding": "1em", "border-radius": "25px" } };
const _hoisted_9 = { style: { "border-width": "1px", "border-style": "solid", "border-color": "black", "padding": "1em", "border-radius": "25px" } };
function _sfc_render(_ctx, _cache, $props, $setup, $data, $options) {
  return openBlock(), createElementBlock("div", null, [
    _cache[47] || (_cache[47] = createStaticVNode("", 47)),
    createBaseVNode("div", _hoisted_1, [
      _cache[4] || (_cache[4] = createStaticVNode("", 11)),
      createBaseVNode("p", null, [
        _cache[0] || (_cache[0] = createTextVNode("It's recommended to separate sections in your prompt with XML markup (e.g. ", -1)),
        createBaseVNode("code", null, "<document> " + toDisplayString(_ctx.document) + " </document>", 1),
        _cache[1] || (_cache[1] = createTextVNode("). See ", -1)),
        _cache[2] || (_cache[2] = createBaseVNode("a", {
          href: "https://docs.anthropic.com/claude/docs/use-xml-tags",
          target: "_blank",
          rel: "noreferrer"
        }, "here", -1)),
        _cache[3] || (_cache[3] = createTextVNode(".", -1))
      ]),
      _cache[5] || (_cache[5] = createBaseVNode("p", null, [
        createBaseVNode("a", {
          href: "https://github.com/svilupp/PromptingTools.jl/blob/3e3a9e7210a9713fefb9f20e77718e6ed2a195c2/src/llm_interface.jl#L429-L443",
          target: "_blank",
          rel: "noreferrer"
        }, "source")
      ], -1))
    ]),
    _cache[48] || (_cache[48] = createStaticVNode("", 133)),
    createBaseVNode("div", _hoisted_2, [
      _cache[10] || (_cache[10] = createStaticVNode("", 9)),
      createBaseVNode("p", null, [
        _cache[6] || (_cache[6] = createTextVNode("!!! Note: The prompt/AITemplate must have a placeholder ", -1)),
        _cache[7] || (_cache[7] = createBaseVNode("code", null, "choices", -1)),
        _cache[8] || (_cache[8] = createTextVNode(" (ie, ", -1)),
        createBaseVNode("code", null, toDisplayString(_ctx.choices), 1),
        _cache[9] || (_cache[9] = createTextVNode(") that will be replaced with the encoded choices", -1))
      ]),
      _cache[11] || (_cache[11] = createStaticVNode("", 21))
    ]),
    _cache[49] || (_cache[49] = createStaticVNode("", 85)),
    createBaseVNode("div", _hoisted_3, [
      _cache[16] || (_cache[16] = createStaticVNode("", 10)),
      createBaseVNode("p", null, [
        _cache[12] || (_cache[12] = createTextVNode("Use double handlebar placeholders (eg, ", -1)),
        createBaseVNode("code", null, toDisplayString(_ctx.name), 1),
        _cache[13] || (_cache[13] = createTextVNode(") to define variables that can be replaced by the ", -1)),
        _cache[14] || (_cache[14] = createBaseVNode("code", null, "kwargs", -1)),
        _cache[15] || (_cache[15] = createTextVNode(" during the AI call (see example).", -1))
      ]),
      _cache[17] || (_cache[17] = createStaticVNode("", 19))
    ]),
    _cache[50] || (_cache[50] = createStaticVNode("", 141)),
    createBaseVNode("div", _hoisted_4, [
      _cache[20] || (_cache[20] = createStaticVNode("", 7)),
      createBaseVNode("p", null, [
        _cache[18] || (_cache[18] = createTextVNode("Builds a history of the conversation to provide the prompt to the API. All unspecified kwargs are passed as replacements such that ", -1)),
        createBaseVNode("code", null, toDisplayString(_ctx.key) + "=>value", 1),
        _cache[19] || (_cache[19] = createTextVNode(" in the template.", -1))
      ]),
      _cache[21] || (_cache[21] = createStaticVNode("", 3))
    ]),
    _cache[51] || (_cache[51] = createStaticVNode("", 3)),
    createBaseVNode("div", _hoisted_5, [
      _cache[24] || (_cache[24] = createStaticVNode("", 7)),
      createBaseVNode("p", null, [
        _cache[22] || (_cache[22] = createTextVNode("Builds a history of the conversation to provide the prompt to the API. All unspecified kwargs are passed as replacements such that ", -1)),
        createBaseVNode("code", null, toDisplayString(_ctx.key) + "=>value", 1),
        _cache[23] || (_cache[23] = createTextVNode(" in the template.", -1))
      ]),
      _cache[25] || (_cache[25] = createStaticVNode("", 3))
    ]),
    _cache[52] || (_cache[52] = createBaseVNode("br", null, null, -1)),
    createBaseVNode("div", _hoisted_6, [
      _cache[28] || (_cache[28] = createStaticVNode("", 7)),
      createBaseVNode("p", null, [
        _cache[26] || (_cache[26] = createTextVNode("Builds a history of the conversation to provide the prompt to the API. All unspecified kwargs are passed as replacements such that ", -1)),
        createBaseVNode("code", null, toDisplayString(_ctx.key) + "=>value", 1),
        _cache[27] || (_cache[27] = createTextVNode(" in the template.", -1))
      ]),
      _cache[29] || (_cache[29] = createBaseVNode("p", null, [
        createTextVNode('Note: Due to its "managed" nature, at most 2 messages can be provided ('),
        createBaseVNode("code", null, "system"),
        createTextVNode(" and "),
        createBaseVNode("code", null, "prompt"),
        createTextVNode(" inputs in the API).")
      ], -1)),
      _cache[30] || (_cache[30] = createBaseVNode("p", null, [
        createBaseVNode("strong", null, "Keyword Arguments")
      ], -1)),
      _cache[31] || (_cache[31] = createBaseVNode("ul", null, [
        createBaseVNode("li", null, [
          createBaseVNode("code", null, "conversation"),
          createTextVNode(": Not allowed for this schema. Provided only for compatibility.")
        ])
      ], -1)),
      _cache[32] || (_cache[32] = createBaseVNode("p", null, [
        createBaseVNode("a", {
          href: "https://github.com/svilupp/PromptingTools.jl/blob/3e3a9e7210a9713fefb9f20e77718e6ed2a195c2/src/llm_ollama_managed.jl#L9-L21",
          target: "_blank",
          rel: "noreferrer"
        }, "source")
      ], -1))
    ]),
    _cache[53] || (_cache[53] = createBaseVNode("br", null, null, -1)),
    createBaseVNode("div", _hoisted_7, [
      _cache[35] || (_cache[35] = createStaticVNode("", 7)),
      createBaseVNode("p", null, [
        _cache[33] || (_cache[33] = createTextVNode("Builds a history of the conversation to provide the prompt to the API. All unspecified kwargs are passed as replacements such that ", -1)),
        createBaseVNode("code", null, toDisplayString(_ctx.key) + "=>value", 1),
        _cache[34] || (_cache[34] = createTextVNode(" in the template.", -1))
      ]),
      _cache[36] || (_cache[36] = createStaticVNode("", 3))
    ]),
    _cache[54] || (_cache[54] = createStaticVNode("", 3)),
    createBaseVNode("div", _hoisted_8, [
      _cache[39] || (_cache[39] = createStaticVNode("", 7)),
      createBaseVNode("p", null, [
        _cache[37] || (_cache[37] = createTextVNode("Builds a history of the conversation to provide the prompt to the API. All unspecified kwargs are passed as replacements such that ", -1)),
        createBaseVNode("code", null, toDisplayString(_ctx.key) + "=>value", 1),
        _cache[38] || (_cache[38] = createTextVNode(" in the template.", -1))
      ]),
      _cache[40] || (_cache[40] = createStaticVNode("", 3))
    ]),
    _cache[55] || (_cache[55] = createStaticVNode("", 5)),
    createBaseVNode("div", _hoisted_9, [
      _cache[45] || (_cache[45] = createStaticVNode("", 12)),
      createBaseVNode("ul", null, [
        createBaseVNode("li", null, [
          createBaseVNode("p", null, [
            _cache[41] || (_cache[41] = createTextVNode("All unspecified kwargs are passed as replacements such that ", -1)),
            createBaseVNode("code", null, toDisplayString(_ctx.key) + "=>value", 1),
            _cache[42] || (_cache[42] = createTextVNode(" in the template.", -1))
          ])
        ]),
        _cache[43] || (_cache[43] = createBaseVNode("li", null, [
          createBaseVNode("p", null, "If a SystemMessage is missing, we inject a default one at the beginning of the conversation.")
        ], -1)),
        _cache[44] || (_cache[44] = createBaseVNode("li", null, [
          createBaseVNode("p", null, "Only one SystemMessage is allowed (ie, cannot mix two conversations different system prompts).")
        ], -1))
      ]),
      _cache[46] || (_cache[46] = createBaseVNode("p", null, [
        createBaseVNode("a", {
          href: "https://github.com/svilupp/PromptingTools.jl/blob/3e3a9e7210a9713fefb9f20e77718e6ed2a195c2/src/llm_shared.jl#L12-L32",
          target: "_blank",
          rel: "noreferrer"
        }, "source")
      ], -1))
    ]),
    _cache[56] || (_cache[56] = createStaticVNode("", 59))
  ]);
}
const reference = /* @__PURE__ */ _export_sfc(_sfc_main, [["render", _sfc_render]]);
export {
  __pageData,
  reference as default
};
