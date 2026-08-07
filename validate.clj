(ns validate
  "Prototype Millstrand sync-time validation (scenarios S2/S6/S7).

  Reads spools.edn plus the spools.local.edn overlay. An override
  replaces an entry's coordinate but inherits its roots/requires/floors;
  it must carry :claims — the release marker whose contract the local
  tree promises to honor — or sync refuses. All arithmetic is offline
  over the two files; nothing is selected or fetched."
  (:require [clojure.edn :as edn]
            [clojure.java.io :as io]
            [clojure.pprint :as pprint]))

(defn marker-ordinal
  "Return the integer ordinal of a release marker like \"v3\".

  Anything else fails loudly: ordering claims must be unambiguous."
  [marker]
  (or (some->> marker (re-matches #"v(\d+)") second parse-long)
      (throw (ex-info "unparseable release marker" {:marker marker}))))

(defn effective-spools
  "Merge the local overlay onto the base allowlist.

  An overriding entry replaces the coordinate keys wholesale but
  inherits :roots, :requires, and :millstrand/min from the base entry, and is
  stamped with its source layer for provenance."
  [base local]
  (let [local (or local {})
        allowed (vec (sort-by str (keys base)))
        unknown (vec (sort-by str (remove (set (keys base)) (keys local))))]
    (when (seq unknown)
      (throw
       (ex-info
        (str "local overlay contains unknown spool families " (pr-str unknown)
             "; allowed keys " (pr-str allowed))
        {:unknown unknown :allowed allowed})))
    (reduce-kv
     (fn [acc lib override]
       (let [inherited (select-keys (get acc lib) [:roots :requires :millstrand/min])]
         (assoc acc lib (assoc (merge inherited override) :source :spools.local.edn))))
     base
     local)))

(defn entry-marker
  "Return the release marker an entry stands on: its tag, or its claim."
  [{:keys [git/tag claims]}]
  (or claims tag))

(defn override-findings
  "Return failure maps for local overrides that claim no base marker."
  [spools]
  (for [[lib entry] spools
        :when (and (:local/root entry) (nil? (:claims entry)))]
    {:error :override-without-claim :spool lib
     :local/root (:local/root entry)
     :fix "add :claims \"vN\" — the release whose contract this tree honors"}))

(defn root-index
  "Return {root-lib {:family lib :marker marker}} over every entry."
  [spools]
  (into {}
        (for [[family entry] spools
              [root _path] (:roots entry)]
          [root {:family family :marker (entry-marker entry)}])))

(defn requirement-findings
  "Return a seq of failure maps for every unsatisfiable requirement."
  [spools]
  (let [index (root-index spools)]
    (for [[requirer {:keys [requires]}] spools
          [root min-marker] requires
          :let [{:keys [family marker]} (get index root)]
          :when (or (nil? family)
                    (< (marker-ordinal marker) (marker-ordinal min-marker)))]
      (if family
        {:error :pin-below-minimum :requirer requirer :requires root
         :minimum min-marker :family family :pinned marker}
        {:error :required-root-not-approved :requirer requirer :requires root
         :minimum min-marker}))))

(defn millstrand-findings
  "Return failure maps for entries whose :millstrand/min exceeds `running`."
  [spools running]
  (for [[lib {:keys [millstrand/min]}] spools
        :when (and min (< (marker-ordinal running) (marker-ordinal min)))]
    {:error :millstrand-below-minimum :spool lib :millstrand/min min :running running}))

(defn suggestions
  "Return {family max-of-minimums} for every family pinned too low."
  [findings]
  (reduce (fn [acc {:keys [family minimum]}]
            (if family
              (update acc family
                      (fn [current]
                        (if (and current (>= (marker-ordinal current)
                                             (marker-ordinal minimum)))
                          current
                          minimum)))
              acc))
          {}
          findings))

(let [running (or (first *command-line-args*)
                  (throw (ex-info "running Millstrand marker required" {})))
      base (:spools (edn/read-string (slurp ".millstrand/spools.edn")))
      local-file (io/file ".millstrand/spools.local.edn")
      local (when (.exists local-file)
              (:spools (edn/read-string (slurp local-file))))
      spools (effective-spools base local)
      ;; staged: shape findings gate the marker arithmetic — an entry
      ;; already refused for having no marker must not also crash or
      ;; double-report inside the arithmetic pass.
      findings (seq (or (seq (override-findings spools))
                        (concat (millstrand-findings spools running)
                                (requirement-findings spools))))]
  (when local
    (println "overlay active:"
             (vec (for [[lib e] spools :when (= :spools.local.edn (:source e))]
                    [lib (:local/root e) (entry-marker e)]))))
  (if findings
    (do (println "SYNC REFUSED\n")
        (doseq [f findings] (pprint/pprint f))
        (println "\nsuggested pins (max of declared minimums):")
        (pprint/pprint (suggestions findings))
        (System/exit 1))
    (println "sync ok: every declared requirement satisfied")))
