// What the page says about each action. The words depend only on the action the server stored and on the computer's name:
// nothing here comes from the link. They say the widest thing the ticket can be used for (docs/app-handoff.md "Limits").
import type { AppHandoffAction } from "@monoptah/protocol";
import type { IconName } from "@/ui/Icon";

export interface ActionWords {
  title: string;
  description: string;
  facts?: { icon: IconName; title: string; description: string }[];
  /** What the app names beside the Mono: only the app and the computer know it. */
  detail?: { icon: IconName; label: string };
}

const LESS = "The computer checks less than this page says";

const reset = (computer: string): Pick<ActionWords, "title" | "description"> => ({
  title: "Reset a Mono's conversation?",
  description: `All messages in this Mono's conversation on ${computer} will be deleted and any active reply will be stopped. This can't be undone. Its soul, memory and habits will be kept.`,
});

/** A change of a Mono's browser. The computer checks a ticket for the Mono, not for one change, so every page says that. */
const browser = (computer: string, words: Pick<ActionWords, "title" | "description" | "detail">): ActionWords => ({
  ...words,
  facts: [
    {
      icon: "alert",
      title: LESS,
      description: `The app changes only what is named here. A changed copy of the app could use this for another browser setting of the Mono or for full access, also of another Mono on ${computer}.`,
    },
  ],
});
/** A step in the vault. The computer checks a ticket for the vault, not for one entry or one step, so every page says that. */
const vault = (computer: string, words: ActionWords): ActionWords => ({
  ...words,
  facts: [
    ...(words.facts ?? []),
    {
      icon: "alert",
      title: LESS,
      description: `The app uses this only for what is named here. A changed copy of the app could use it to see, change or delete any one entry of the vault on ${computer}.`,
    },
  ],
});
const ALSO = "A new name, username or note typed with it is saved too.";
const NEW_SITE = { icon: "link", label: "New site" } as const;
const PROFILE = { icon: "account", label: "Browser profile" } as const;
const PROFILE_AND_TRUST = { icon: "account", label: "Trust level and browser profile" } as const;
const SITE = { icon: "link", label: "Site" } as const;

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
    facts: [
      { icon: "file", title: "Session files are kept", description: "As chosen in the app" },
      { icon: "alert", title: LESS, description: "A changed copy of the app could use this to delete the AI provider's session files too." },
    ],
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
  "device-confirm": (computer) => ({
    title: "Confirm a new device?",
    description: `It can then read the same projects and Monos on ${computer} as the device that asks, with their chats and files. It cannot change anything.`,
  }),
  "vault-value": (computer) => vault(computer, { title: "Change a vault value?", description: `The value of this entry on ${computer} is replaced by the one typed in the app. The old value is gone. ${ALSO}` }),
  "vault-site": (computer) =>
    vault(computer, { title: "Change a vault entry's site?", description: `Monos on ${computer} type the value of this entry only on its site. That site changes. ${ALSO}`, detail: NEW_SITE }),
  "vault-value-site": (computer) =>
    vault(computer, {
      title: "Change a vault value and its site?",
      description: `The value of this entry on ${computer} is replaced by the one typed in the app, and Monos type it only on the new site. The old value is gone. ${ALSO}`,
      detail: NEW_SITE,
    }),
  "vault-remove": (computer) => vault(computer, { title: "Delete a vault entry?", description: `This entry and its value are deleted from ${computer}. Monos can no longer use it. This can't be undone.` }),
  "vault-reveal": (computer) =>
    vault(computer, {
      title: "Show a vault value?",
      description: `The app gets the value of this entry from ${computer}, to show it or to copy it.`,
      facts: [{ icon: "lock", title: "This server cannot read it", description: `${computer} encrypts it for the device that asks` }],
    }),
  "mono-browser-on": (computer) =>
    browser(computer, {
      title: "Let a Mono use the browser?",
      description: `This Mono can open pages in a browser on ${computer}, with the accounts signed in to its profile. It starts with the trust level and sites it is set to there.`,
      detail: PROFILE_AND_TRUST,
    }),
  "mono-browser-profile": (computer) =>
    browser(computer, { title: "Change a Mono's browser profile?", description: `This Mono gets the accounts and pages signed in to another browser profile on ${computer}.`, detail: PROFILE }),
  "mono-browser-act": (computer) =>
    browser(computer, { title: "Let a Mono act in the browser?", description: `Its trust level becomes "Act for me": it clicks, types and sends in the browser on ${computer}, and asks before risky steps.` }),
  "mono-browser-full-auto": (computer) =>
    browser(computer, {
      title: "Turn on Full auto in the browser?",
      description: `This Mono acts in the browser on ${computer} without asking first. Something harmful in a page it reads could make it do damage. Payments and banking still ask.`,
    }),
  "mono-browser-unblock": (computer) =>
    browser(computer, { title: "Unblock a site for a Mono?", description: `This Mono may open a site in the browser on ${computer} that is blocked for it now.`, detail: SITE }),
  "mono-browser-allow": (computer) =>
    browser(computer, { title: "Allow a Mono one more site?", description: `This Mono opens only listed sites in the browser on ${computer}. One more is added to that list.`, detail: SITE }),
  "mono-browser-any-site": (computer) =>
    browser(computer, { title: "Let a Mono open any site?", description: `This Mono is limited to one site in the browser on ${computer}. The limit is removed, so it may open every site that is not blocked.` }),
};

export const wordsOf = (action: AppHandoffAction, computer: string): ActionWords => WORDS[action](computer);
