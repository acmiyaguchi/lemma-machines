;; Quint shapes (issue #1, docs/machine-language.md#initialization): a
;; zero-parameter init, a single state field and both together behave like
;; the shape-control machine they vary. Each machine gets an initialization,
;; an enabled step and a rejection, all inside its domain.fnl, so the
;; generated model must agree with them too. Every expectation is written
;; from the reference, not captured from a run.
{:category :shapes
 :cases [{:id :shapes/control-init
          :machine :verification/fixtures/shape-control/machine.fnl
          :quint-domain? true
          :init [1]
          :post {:n 1 :on true}}
         {:id :shapes/control-tick
          :machine :verification/fixtures/shape-control/machine.fnl
          :quint-domain? true
          :pre {:n 0 :on true}
          :input {:type :tick}
          :enabled [:tick]
          :post {:n 1 :on true}}
         {:id :shapes/control-tick-at-cap-disabled
          :machine :verification/fixtures/shape-control/machine.fnl
          :quint-domain? true
          :pre {:n 3 :on true}
          :input {:type :tick}
          :enabled []
          :raises "shape-control: no action accepts input tick"}
         {:id :shapes/nullary-init
          :machine :verification/fixtures/nullary-init/machine.fnl
          :quint-domain? true
          :init []
          :post {:n 0 :on true}}
         {:id :shapes/nullary-tick-to-cap
          :machine :verification/fixtures/nullary-init/machine.fnl
          :quint-domain? true
          :pre {:n 2 :on true}
          :input {:type :tick}
          :enabled [:tick]
          :post {:n 3 :on true}}
         {:id :shapes/nullary-tick-when-off-disabled
          :machine :verification/fixtures/nullary-init/machine.fnl
          :quint-domain? true
          :pre {:n 1 :on false}
          :input {:type :tick}
          :enabled []
          :raises "nullary-init: no action accepts input tick"}
         {:id :shapes/single-field-init
          :machine :verification/fixtures/single-field/machine.fnl
          :quint-domain? true
          :init [1]
          :post {:level 1}}
         {:id :shapes/single-field-raise
          :machine :verification/fixtures/single-field/machine.fnl
          :quint-domain? true
          :pre {:level 1}
          :input {:type :raise :by 2}
          :enabled [:raise]
          :post {:level 3}}
         {:id :shapes/single-field-overshoot-disabled
          :machine :verification/fixtures/single-field/machine.fnl
          :quint-domain? true
          :pre {:level 2}
          :input {:type :raise :by 2}
          :enabled []
          :raises "single-field: no action accepts input raise"}
         {:id :shapes/nullary-single-init
          :machine :verification/fixtures/nullary-single/machine.fnl
          :quint-domain? true
          :init []
          :post {:n 0}}
         {:id :shapes/nullary-single-tick
          :machine :verification/fixtures/nullary-single/machine.fnl
          :quint-domain? true
          :pre {:n 1}
          :input {:type :tick}
          :enabled [:tick]
          :post {:n 2}}
         {:id :shapes/nullary-single-tick-at-cap-disabled
          :machine :verification/fixtures/nullary-single/machine.fnl
          :quint-domain? true
          :pre {:n 2}
          :input {:type :tick}
          :enabled []
          :raises "nullary-single: no action accepts input tick"}]}
