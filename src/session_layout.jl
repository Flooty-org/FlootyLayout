abstract type AbstractSessionLayout end

struct SessionPanel
    name::String
    visible::Bool
    locked::Bool
end

struct SessionLayout <: AbstractSessionLayout
    kind::Symbol
    panels::Vector{SessionPanel}
    workspace::Bool
    terminal::Bool
end

const CHAT_LAYOUT = SessionLayout(:chat,
    SessionPanel[SessionPanel("terminal", false, true),
                 SessionPanel("chat", true, false),
                 SessionPanel("workspace", false, true)],
    false, false)

const TERMINAL_LAYOUT = SessionLayout(:terminal,
    SessionPanel[SessionPanel("terminal", true, false),
                 SessionPanel("chat", true, false),
                 SessionPanel("workspace", true, false)],
    true, true)

const BROWSER_LAYOUT = SessionLayout(:browser,
    SessionPanel[SessionPanel("browser", true, false),
                 SessionPanel("chat", true, false),
                 SessionPanel("workspace", false, true)],
    false, false)

# Editor / compound-child layout: the editor is the focus, the parent's
# terminal interface folds to a strip, chat and workspace stay available as
# siblings so the child can report back into the same conversation.
const EDITOR_LAYOUT = SessionLayout(:editor,
    SessionPanel[SessionPanel("editor", true, false),
                 SessionPanel("terminal", true, false),
                 SessionPanel("chat", true, false),
                 SessionPanel("workspace", true, false)],
    true, true)

const LAYOUTS = Dict{Symbol, SessionLayout}(
    :chat => CHAT_LAYOUT,
    :terminal => TERMINAL_LAYOUT,
    :browser => BROWSER_LAYOUT,
    :editor => EDITOR_LAYOUT,
)

layoutForSessionKind(kind::Symbol) = get(LAYOUTS, kind, TERMINAL_LAYOUT)
layoutForSessionKind(kind::AbstractString) = layoutForSessionKind(Symbol(lowercase(String(kind))))
layoutForSession(_kind::Symbol, remote::AbstractString = "") = layoutForSessionKind(:terminal)
layoutForSession(_kind::AbstractString, remote::AbstractString = "") = layoutForSessionKind(Symbol(lowercase(String(_kind))))
layoutPanels(layout::SessionLayout) = copy(layout.panels)
layoutPanels(kind::Symbol) = layoutPanels(layoutForSessionKind(kind))
workspaceVisible(layout::SessionLayout) = layout.workspace
terminalVisible(layout::SessionLayout) = layout.terminal