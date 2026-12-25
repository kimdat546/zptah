// The way back to the app. The address is a constant: nothing in the page's link or in the server's answers can change it.
export const APP_CALLBACK = "zptah://app-handoff";

export type HandoffResult = { code: string } | { error: "cancelled" };

export function callbackUrl(state: string, result: HandoffResult): string {
  return `${APP_CALLBACK}?${new URLSearchParams({ ...result, state }).toString()}`;
}

/** `replace`, so the code does not stay in the history. A separate object so that tests can watch it. */
export const navigation = {
  leave(url: string): void {
    window.location.replace(url);
  },
};
