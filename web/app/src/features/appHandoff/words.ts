// What the page says about each action. The words depend only on the action the server stored and on the computer's name:
// nothing here comes from the link. They say the widest thing the ticket can be used for (docs/app-handoff.md "Limits").
import type { AppHandoffAction } from "@monoptah/protocol";
import type { IconName } from "@/ui/Icon";

export interface ActionWords {
  title: string;
  description: string;
  facts?: { icon: IconName; title: string; description: string }[];
}

const reset = (computer: string): Pick<ActionWords, "title" | "description"> => ({
  title: "Reset a Mono's conversation?",
  description: `All messages in this Mono's conversation on ${computer} will be deleted and any active reply will be stopped. This can't be undone. Its soul, memory and habits will be kept.`,
});

const WORDS: Record<AppHandoffAction, (computer: string) => ActionWords> = {
  "selection-widen": (computer) => ({
    title: "Show a device more?",
    description: `The zptah app asks to see more of ${computer}. It adds what you picked in the app. This can be any project or Mono there, including ones made later.`,
  }),
  "mono-full-access": (computer) => ({
    title: "Give a Mono full access?",
    description: `The zptah app asks to let a Mono run commands and change files on ${computer} without asking first. This also allows changes to the Mono's browser settings. ${computer} does not check the name again, so a changed copy of the app could use this for another Mono there.`,
  }),
  "mono-reset": (computer) => ({
    ...reset(computer),
    facts: [{ icon: "file", title: "Session files are kept", description: "As chosen in the app" }],
  }),
  "mono-reset-files": (computer) => ({
    ...reset(computer),
    facts: [{ icon: "trash", title: "Session files are deleted too", description: `The AI provider's files of this conversation on ${computer}. They can't be recovered.` }],
  }),
  "mono-delete": (computer) => ({
    title: "Delete a Mono?",
    description: `This Mono is removed from ${computer} for good and its running work stops. This can't be undone from the app.`,
    facts: [
      { icon: "trash", title: "Removed", description: "The Mono itself, its browser data and its action log" },
      { icon: "file", title: "Kept", description: `Its saved conversation, sessions and notes, and its folder on ${computer} with its soul, memory and habits` },
    ],
  }),
};

export const wordsOf = (action: AppHandoffAction, computer: string): ActionWords => WORDS[action](computer);
