import { defineModule } from "../define.ts";
import { approve, describeRequest, exchangeAction, exchangeSignIn, options, startAction, startSignIn, status } from "./handlers.ts";

export const routes = defineModule("handoff", {
  "GET /api/auth/app": status,
  "POST /api/auth/app/start": startSignIn,
  "POST /api/auth/app/describe": describeRequest,
  "POST /api/auth/app/options": options,
  "POST /api/auth/app/approve": approve,
  "POST /api/auth/app/exchange": exchangeSignIn,
  "POST /api/app/actions/start": startAction,
  "POST /api/app/actions/exchange": exchangeAction,
});
