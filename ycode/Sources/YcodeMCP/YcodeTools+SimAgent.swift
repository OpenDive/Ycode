// `ycode mcp`'s simulator agent tools (docs/beta7/b7-simagent.md §5): the
// table `ycrun mcp` serves (YcodeSimControl/SimAgentTools.swift), adapted
// into MCPTools. Each call runs off the main actor (it waits on the device).

import Foundation
import YcodeAssistant
import YcodeSimControl

extension YcodeMCPHost {
    var simAgentTools: [MCPTool] { Self.simAgentTools() }

    /// The tools, for a server or a skill; `env` reaches the devices (default: ycrun's own settings).
    public static func simAgentTools(env: YcrunEnvironment = YcrunEnvironment(out: { FileHandle.standardError.write(Data(($0 + "\n").utf8)) })) -> [MCPTool] {
        SimAgentTools.all.map { t in
            let schema = (try? AnyJSON.parse(t.inputSchema)) ?? ["type": "object"]
            return MCPTool(name: t.name, title: t.title, description: t.description, inputSchema: schema,
                           annotations: MCPToolAnnotations(readOnly: t.readOnly, destructive: t.destructive, idempotent: t.readOnly)) { call in
                if let i = call.int("index"), i < 0 { throw MCPToolError("index is 0 or more (0 is the first match)") }
                let data = (try? JSONEncoder().encode(AnyJSON.object(call.arguments))) ?? Data("{}".utf8)
                let out = await Task.detached {
                    let args = (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
                    return SimAgentTools.call(t.name, arguments: args, env: env)
                }.value
                var content: [AnyJSON] = [.textBlock(out.text)]
                if let png = out.png { content.append(.imageBlock(png)) }
                return MCPToolResult(content: content, structured: out.structured.flatMap { try? AnyJSON.parse($0) }, isError: out.isError)
            }
        }
    }
}
