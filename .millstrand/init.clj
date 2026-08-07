(require '[millstrand.api.current.alpha :as current]
         '[millstrand.api.runtime.alpha :as runtime])

(def rt (current/runtime))

(runtime/module! rt :millstrand/spools-batteries
  {:ns 'millstrand.spools.batteries
   :spools ['millstrand.spools/batteries]
   :required? true})

(runtime/module! rt :guild
  {:ns 'millstrand.spools.guild
   :spools ['millstrand.spools/guild]
   :required? true})

(runtime/module! rt :kanban
  {:ns 'ct.spools.kanban
   :spools ['codethread/kanban]
   :after [:guild]
   :required? true})

(runtime/module! rt :notebook
  {:ns 'ct.spools.notebook
   :spools ['ct.spools/notebook]
   :required? true})

(runtime/module! rt :notebook2
  {:ns 'ct.spools.notebook2
   :spools ['ct.spools/notebook2]
   :after [:notebook]
   :required? true})

(runtime/module! rt :review
  {:ns 'ct.spools.review
   :spools ['ct.spools/review]
   :after [:notebook]
   :required? true})

(runtime/module! rt :standup
  {:ns 'avh.spools.standup
   :spools ['avh.spools/standup 'ct.spools/notebook]
   :after [:notebook :review]
   :required? true})

(runtime/module! rt :tidy
  {:ns 'mira.spools.tidy
   :spools ['mira.spools/tidy 'ct.spools/review]
   :after [:notebook :review]
   :required? true})
