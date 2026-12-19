import { readFileSync } from "node:fs";

import type {
  BeforeAgentStartEvent,
  BeforeAgentStartEventResult,
  ExtensionAPI,
  ExtensionContext,
} from "@earendil-works/pi-coding-agent";

interface MCPServers {
  mcpServers: Record<string, any>;
}

function readJSONSync<T>(path: string): T {
  const data = readFileSync(path);
  return JSON.parse(data);
}

export default function injectContext(pi: ExtensionAPI) {
  pi.on(
    "before_agent_start",
    async (
      event: BeforeAgentStartEvent,
      ctx: ExtensionContext,
    ): Promise<BeforeAgentStartEventResult> => {
      const modelId = ctx.model?.id ?? "unknown";
      const provider = ctx.model?.provider ?? "unknown";
      const modelName = ctx.model?.name ?? modelId;

      const manifest: Record<string, string> = {
        HARNESS_NAME: "PiSec+",
        MODEL_ID: `${modelId} (fq. ${provider}/${modelId})`,
        MODEL_NAME: modelName,
      };

      try {
        const mcp = readJSONSync<MCPServers>(
          // @ts-ignore
          `${process.env.PI_CODING_AGENT_DIR}/mcp.json`,
        );
        manifest.AVAILABLE_MCP_SERVERS = Object.keys(mcp.mcpServers).join(", ");
      } finally {
      }

      return {
        systemPrompt: event.systemPrompt + "---\n\n" +
          Object.entries(manifest).map(([k, v]) => `[System Info] ${k}: ${v}`)
            .join("\n\n"),
      };
    },
  );
}
