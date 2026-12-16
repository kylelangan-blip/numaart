import { StrictMode } from "react";
import { createRoot } from "react-dom/client";
import MissedCallDispatch from "./App.jsx";

createRoot(document.getElementById("root")).render(
  <StrictMode>
    <MissedCallDispatch />
  </StrictMode>
);
