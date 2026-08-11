(ns spool-consumer.example
  "A tiny published consumer proving Millstrand authoring analysis is imported."
  (:require [millstrand.api.millstrand.alpha :as millstrand]))

(millstrand/defquery active-example
  "Return active example entries."
  {:usage "active example entries"}
  [:= [:attr :status] "active"])
