// Route of /authorize: the page the iPhone app opens to have a request confirmed (docs/app-handoff.md). Public: the request
// comes in the fragment, which features/appHandoff/fragment.ts takes out before the router starts.
import { createFileRoute } from "@tanstack/react-router";
import { AuthorizeScreen } from "@/features/appHandoff/AuthorizeScreen";

export const Route = createFileRoute("/authorize")({
  component: AuthorizeScreen,
});
