# Discrete maths (`src/theory/`)

Route: `/discrete-maths` (#56).

One topic, not a syllabus: `(Aᵏ)[s][v]` counts the walks of length k from s to v. A k-layer GCN
multiplies by `Âᵏ`, so node s hears only from nodes where row s of that power is nonzero. The page
steps a BFS (breadth-first search) one layer per press and shows that row beside it. The band layout
is in [`model-page-pattern.md`](../standards/model-page-pattern.md) §7.

- **The claim is a theorem, and `theory/walks.test.ts` tests it as one,** over every catalogue graph,
  source and k the page can show. Row s of `(A + I)ᵏ` is nonzero *exactly* on the BFS ball of radius
  k. Without the self-loop, on a bipartite graph, it is nonzero exactly at distances up to k with k's
  parity, so at odd k the source cannot hear itself. That is why GCN adds `I`.
- **The ✓/✗ is computed from the two halves, never narrated,** so a bug in either shows on screen.
- **Check each result against an independent reference:**
  - BFS against Floyd–Warshall, and walk counts against brute-force enumeration.
  - `bipartite` against "no closed walk of odd length", not a BFS 2-colouring.
  - Petersen against its spectrum, `trace(Aᵏ) = 3ᵏ + 5 + 4(−2)ᵏ`.
  - The karate club against networkx: 78 edges, the degree sequence, 45 triangles, diameter 5.
- **Zachary's data comes from networkx's own matrix, not from memory.** Its *weights* are asymmetric
  (22–33 is nonzero in one direction only). networkx adds an edge where either direction is nonzero,
  and so does `theory/graphs.ts`.
- **Three bands and no worker.** `no-load-band` explains the absent one, and the route test stubs
  `Worker`.
- **Step is a real trigger.** Choosing a graph or a source runs nothing and *clears* the result. The
  A / A + I switch sits in OUTPUT because it re-reads the k on screen.
- **Small graphs are SVG, not canvas.** Each node carries `data-dist` and `data-walks`, so a spec names
  a node's distance. `just fe-e2e-discrete` asserts published answers: Petersen reaches all 10 nodes in
  2 steps, and on C₈ one step of `A` leaves node 0 with 0 walks back to itself.
