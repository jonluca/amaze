#include "CPrismOptimizer.h"

#include "Highs.h"

#include <algorithm>
#include <array>
#include <bitset>
#include <cmath>
#include <cstdint>
#include <set>
#include <utility>
#include <vector>

namespace {

constexpr double kProofTolerance = 1e-6;
constexpr std::array<int, 4> kRowDelta = {-1, 1, 0, 0};
constexpr std::array<int, 4> kColumnDelta = {0, 0, -1, 1};

struct Cancelled {};

struct Cancellation {
    PrismOptimizerCancelCallback callback;
    void *context;
    bool interrupted = false;

    bool check() {
        interrupted = interrupted || (callback && callback(context) != 0);
        return interrupted;
    }

    void poll() {
        if (check()) throw Cancelled{};
    }
};

struct Edge {
    int source;
    int destination;
    uint8_t direction;
    std::vector<int> painted;
};

struct Graph {
    int width;
    int height;
    int start;
    int openCount = 0;
    std::vector<uint8_t> open;
    std::vector<uint8_t> initiallyPainted;
    int remainingCount = 0;
    std::vector<int> nodes;
    std::vector<Edge> edges;
    std::vector<std::vector<int>> outgoing;
    std::vector<std::vector<int>> incoming;
    std::vector<std::vector<int>> requirements;
    std::vector<size_t> independent;
};

PrismOptimizerResult failure(PrismOptimizerStatus status) {
    return {status, -1, 0, -1};
}

// Compute dominators of each stop by intersecting the predecessor sets.
// Any path painting a requirement first reaches the source of one of its
// swipes, then its destination. All stops common to those alternatives must
// be visited, and the first arrival cannot come from a dominated stop.
void addDominatorCuts(Graph &graph, Cancellation &cancellation) {
    using Stops = std::bitset<256>;
    std::vector<Stops> dominators(graph.nodes.size(), Stops{}.set());
    dominators[0].reset().set(0);
    bool changed;
    do {
        cancellation.poll();
        changed = false;
        for (size_t node = 1; node < graph.nodes.size(); ++node) {
            Stops common;
            common.set();
            for (int edge : graph.incoming[node])
                common &= dominators[graph.edges[edge].source];
            common.set(node);
            if (dominators[node] != common) {
                dominators[node] = common;
                changed = true;
            }
        }
    } while (changed);
    Stops mandatory;
    for (const auto &requirement : graph.requirements) {
        Stops common;
        common.set();
        for (int edge : requirement) {
            const auto &swipe = graph.edges[edge];
            Stops stops = dominators[swipe.source];
            common &= stops.set(swipe.destination);
        }
        mandatory |= common;
    }
    for (size_t node = 1; node < graph.nodes.size(); ++node) {
        if (!mandatory[node]) continue;
        std::vector<int> firstEntry;
        for (int edge : graph.incoming[node])
            if (!dominators[graph.edges[edge].source][node])
                firstEntry.push_back(edge);
        graph.requirements.push_back(std::move(firstEntry));
    }
    // A reversible pair of stops can otherwise satisfy both individual
    // arrival constraints by cycling in isolation. Require a first arrival
    // from outside each such pair containing a mandatory stop.
    for (size_t node = 1; node < graph.nodes.size(); ++node) {
        if (!mandatory[node]) continue;
        for (int outgoing : graph.outgoing[node]) {
            const int other = graph.edges[outgoing].destination;
            if (other == 0 || (mandatory[other] && other < static_cast<int>(node))) continue;
            bool twoWay = false;
            for (int edge : graph.outgoing[other]) {
                if (graph.edges[edge].destination == static_cast<int>(node)) twoWay = true;
            }
            if (!twoWay) continue;
            std::vector<int> firstEntry;
            for (int vertex : {static_cast<int>(node), other}) {
                for (int edge : graph.incoming[vertex]) {
                    const auto &visited = dominators[graph.edges[edge].source];
                    if (!visited[node] && !visited[other])
                        firstEntry.push_back(edge);
                }
            }
            std::sort(firstEntry.begin(), firstEntry.end());
            graph.requirements.push_back(std::move(firstEntry));
        }
    }
}

Graph makeGraph(int width, int height, const uint8_t *open, int start,
                const uint8_t *initiallyPainted,
                Cancellation &cancellation) {
    Graph graph{};
    graph.width = width;
    graph.height = height;
    graph.start = start;
    graph.open.assign(open, open + width * height);
    graph.openCount = static_cast<int>(std::count(graph.open.begin(), graph.open.end(), 1));
    graph.initiallyPainted.assign(width * height, 0);
    if (initiallyPainted)
        std::copy(initiallyPainted, initiallyPainted + width * height, graph.initiallyPainted.begin());
    else
        graph.initiallyPainted[start] = 1;
    graph.remainingCount = graph.openCount - static_cast<int>(
        std::count(graph.initiallyPainted.begin(), graph.initiallyPainted.end(), 1));
    graph.nodes.push_back(start);
    std::vector<int> index(width * height, -1);
    index[start] = 0;

    // Only wall-stop positions (and the supplied start) are movement states.
    for (size_t source = 0; source < graph.nodes.size(); ++source) {
        cancellation.poll();
        const int sourceCell = graph.nodes[source];
        for (uint8_t direction = 0; direction < 4; ++direction) {
            int row = sourceCell / width;
            int column = sourceCell % width;
            std::vector<int> painted;
            while (true) {
                const int nextRow = row + kRowDelta[direction];
                const int nextColumn = column + kColumnDelta[direction];
                if (nextRow < 0 || nextRow >= height || nextColumn < 0 || nextColumn >= width)
                    break;
                const int nextCell = nextRow * width + nextColumn;
                if (!graph.open[nextCell]) break;
                row = nextRow;
                column = nextColumn;
                painted.push_back(nextCell);
            }
            if (painted.empty()) continue;
            const int destination = painted.back();
            if (index[destination] < 0) {
                index[destination] = static_cast<int>(graph.nodes.size());
                graph.nodes.push_back(destination);
            }
            graph.edges.push_back({static_cast<int>(source), index[destination], direction,
                                   std::move(painted)});
        }
    }

    graph.outgoing.resize(graph.nodes.size());
    graph.incoming.resize(graph.nodes.size());
    std::vector<std::vector<int>> coveringEdges(width * height);
    for (size_t edge = 0; edge < graph.edges.size(); ++edge) {
        const auto &value = graph.edges[edge];
        graph.outgoing[value.source].push_back(static_cast<int>(edge));
        graph.incoming[value.destination].push_back(static_cast<int>(edge));
        for (int cell : value.painted) coveringEdges[cell].push_back(static_cast<int>(edge));
    }

    for (int cell = 0; cell < width * height; ++cell) {
        if (!graph.open[cell] || graph.initiallyPainted[cell]) continue;
        if (coveringEdges[cell].empty()) {
            graph.requirements.clear();
            return graph;
        }
        graph.requirements.push_back(std::move(coveringEdges[cell]));
    }
    if (graph.requirements.empty()) return graph;
    addDominatorCuts(graph, cancellation);
    // If every edge satisfying A also satisfies B, we can drop B. Keep
    // only inclusion-minimal requirements. This changes no feasible route.
    std::sort(graph.requirements.begin(), graph.requirements.end(),
              [](const auto &left, const auto &right) {
                  return left.size() == right.size() ? left < right : left.size() < right.size();
              });
    if (graph.requirements.front().empty()) return graph;
    std::vector<std::vector<int>> necessary;
    // A sorted subset starts with an edge of its candidate superset.
    // Index each retained row by that first edge to avoid quadratic scans.
    std::vector<int> first(graph.edges.size(), -1), next;
    for (auto &requirement : graph.requirements) {
        cancellation.poll();
        const bool redundant = std::any_of(requirement.begin(), requirement.end(), [&](int edge) {
            for (int i = first[edge]; i >= 0; i = next[i]) {
                const auto &kept = necessary[i];
                if (std::includes(requirement.begin(), requirement.end(), kept.begin(), kept.end()))
                    return true;
            }
            return false;
        });
        if (!redundant) {
            const int edge = requirement.front();
            next.push_back(first[edge]);
            first[edge] = static_cast<int>(necessary.size());
            necessary.push_back(std::move(requirement));
        }
    }
    graph.requirements = std::move(necessary);
    return graph;
}

// Normalize harmless blocked swipes and stop at the actual completion. Never
// trust a supplied route length: only a replayed, fully covering route is an UB.
std::vector<int> verifiedHint(const Graph &graph, const uint8_t *directions,
                              int count, Cancellation &cancellation) {
    if (!directions || count <= 0) return {};
    auto painted = graph.initiallyPainted;
    int remaining = graph.remainingCount;
    int position = 0;
    std::vector<int> route;
    for (int index = 0; index < count && remaining > 0; ++index) {
        cancellation.poll();
        if (directions[index] > 3) return {};
        for (int edge : graph.outgoing[position]) {
            const auto &value = graph.edges[edge];
            if (value.direction != directions[index]) continue;
            route.push_back(edge);
            for (int cell : value.painted) {
                if (!painted[cell]) {
                    painted[cell] = 1;
                    --remaining;
                }
            }
            position = value.destination;
            break;
        }
    }
    return remaining == 0 ? route : std::vector<int>{};
}

// Compute every avoid-one-requirement reachability test in parallel.
// If B cannot be reached without satisfying A, a search tracking B can
// omit A. Keep all the original rows to strengthen the LP relaxation.
std::vector<size_t> independentRequirements(const Graph &graph, Cancellation &cancellation) {
    // Each stop has at most two reversible neighbors (one per axis), so
    // original cells, mandatory stops and reversible pairs total ≤ 3×256.
    using Mask = std::bitset<3 * 256>;
    std::vector<Mask> allowed(graph.edges.size(), Mask{}.set());
    for (size_t i = 0; i < graph.requirements.size(); ++i)
        for (int edge : graph.requirements[i]) allowed[edge].reset(i);

    // Bit i marks a path avoiding every swipe that satisfies requirement i.
    std::vector<Mask> reachable(graph.nodes.size());
    reachable[0].set();
    bool changed;
    do {
        cancellation.poll();
        changed = false;
        for (size_t i = 0; i < graph.edges.size(); ++i) {
            const auto &edge = graph.edges[i];
            auto &target = reachable[edge.destination];
            const auto updated = target | (reachable[edge.source] & allowed[i]);
            if (updated != target) {
                target = updated;
                changed = true;
            }
        }
    } while (changed);
    // Work backwards, keeping one representative of equivalent requirements.
    // A removed prerequisite is still implied if its witness is later removed:
    // the next witness implies both by transitivity.
    Mask needed;
    needed.set();
    for (size_t i = graph.requirements.size(); i-- > 0;) {
        if (!needed[i]) continue;
        Mask alternatives;
        for (int edge : graph.requirements[i])
            alternatives |= reachable[graph.edges[edge].source] & allowed[edge];
        needed &= alternatives.set(i);
    }
    std::vector<size_t> required;
    for (size_t i = 0; i < graph.requirements.size(); ++i)
        if (needed[i]) required.push_back(i);
    return required;
}

// The allocation cap selects an algorithm. It never limits the exact solver,
// which falls through to MIP for larger remaining problems.
bool solveSmallGraph(const Graph &graph, std::vector<int> &route,
                     bool &infeasible, Cancellation &cancellation) {
    constexpr uint32_t kMaximumStates = 1u << 16;
    const auto &required = graph.independent;
    const auto requirementCount = required.size();
    const uint32_t nodeCount = static_cast<uint32_t>(graph.nodes.size());
    if (requirementCount >= 20 || (uint64_t{1} << requirementCount) * nodeCount > kMaximumStates)
        return false;
    const uint32_t complete = (uint32_t{1} << requirementCount) - 1;
    std::vector<uint32_t> edgeMasks(graph.edges.size(), 0);
    for (size_t requirement = 0; requirement < requirementCount; ++requirement) {
        for (int edge : graph.requirements[required[requirement]])
            edgeMasks[edge] |= uint32_t{1} << requirement;
    }
    const auto stateCount = (complete + 1) * nodeCount;
    std::vector<int> parent(stateCount, -1);
    std::vector<int> parentEdge(stateCount, -1);
    std::vector<uint32_t> queue{0};
    parent[0] = 0;
    for (size_t head = 0; head < queue.size(); ++head) {
        if ((head & 255) == 0) cancellation.poll();
        const uint32_t state = queue[head];
        const uint32_t mask = state / nodeCount;
        const uint32_t node = state % nodeCount;
        for (int edge : graph.outgoing[node]) {
            const uint32_t nextMask = mask | edgeMasks[edge];
            const uint32_t next = nextMask * nodeCount + graph.edges[edge].destination;
            if (parent[next] != -1) continue;
            parent[next] = static_cast<int>(state);
            parentEdge[next] = edge;
            if (nextMask == complete) {
                for (uint32_t cursor = next; cursor != 0; cursor = parent[cursor])
                    route.push_back(parentEdge[cursor]);
                std::reverse(route.begin(), route.end());
                cancellation.poll();
                return true;
            }
            queue.push_back(next);
        }
    }
    infeasible = true;
    return true;
}

// Repeatedly take a shortest path that paints a new cell. This cheaply supplies
// a feasible incumbent and substantially tightens the route-length bound.
// Directed mazes can trap this heuristic, so a failed attempt supplies no bound.
std::vector<int> greedyRoute(const Graph &graph, int directionOffset,
                             Cancellation &cancellation) {
    auto painted = graph.initiallyPainted;
    int remaining = graph.remainingCount;
    int position = 0;
    std::vector<int> route;
    std::vector<int> parentEdge(graph.nodes.size());
    std::vector<int> segment;
    std::vector<int> queue;
    queue.reserve(graph.nodes.size());
    while (remaining > 0) {
        cancellation.poll();
        std::fill(parentEdge.begin(), parentEdge.end(), -1);
        queue.clear();
        queue.push_back(position);
        parentEdge[position] = -2;
        int paintingEdge = -1;
        for (size_t head = 0; head < queue.size() && paintingEdge < 0; ++head) {
            const int node = queue[head];
            // Rotating tie breaks cheaply diversifies the incumbent candidates.
            for (int offset = 0; offset < 4 && paintingEdge < 0; ++offset) {
                const int direction = (offset + directionOffset) % 4;
                for (int edge : graph.outgoing[node]) {
                    const auto &value = graph.edges[edge];
                    if (value.direction != direction) continue;
                    if (std::any_of(value.painted.begin(), value.painted.end(),
                                    [&painted](int cell) { return !painted[cell]; })) {
                        paintingEdge = edge;
                        break;
                    }
                    if (parentEdge[value.destination] == -1) {
                        parentEdge[value.destination] = edge;
                        queue.push_back(value.destination);
                    }
                }
            }
        }
        if (paintingEdge < 0) return {};
        segment.clear();
        segment.push_back(paintingEdge);
        for (int node = graph.edges[paintingEdge].source; node != position;) {
            const int edge = parentEdge[node];
            segment.push_back(edge);
            node = graph.edges[edge].source;
        }
        for (auto iterator = segment.rbegin(); iterator != segment.rend(); ++iterator) {
            const auto &value = graph.edges[*iterator];
            route.push_back(*iterator);
            position = value.destination;
            for (int cell : value.painted) {
                if (!painted[cell]) {
                    painted[cell] = 1;
                    --remaining;
                }
            }
        }
    }
    return route;
}

struct MatrixBuilder {
    HighsLp lp;

    explicit MatrixBuilder(int columns) {
        lp.num_col_ = columns;
        lp.num_row_ = 0;
        lp.sense_ = ObjSense::kMinimize;
        lp.a_matrix_.format_ = MatrixFormat::kRowwise;
        lp.a_matrix_.start_.assign(1, 0);
    }

    void row(const std::vector<std::pair<int, double>> &terms, double lower, double upper) {
        // Consolidate contributions before passing a sparse matrix to HiGHS.
        auto sorted = terms;
        std::sort(sorted.begin(), sorted.end(), [](const auto &left, const auto &right) {
            return left.first < right.first;
        });
        for (size_t index = 0; index < sorted.size();) {
            const int column = sorted[index].first;
            double value = 0;
            do { value += sorted[index++].second; }
            while (index < sorted.size() && sorted[index].first == column);
            if (value == 0) continue;
            lp.a_matrix_.index_.push_back(column);
            lp.a_matrix_.value_.push_back(value);
        }
        lp.a_matrix_.start_.push_back(static_cast<HighsInt>(lp.a_matrix_.index_.size()));
        lp.row_lower_.push_back(lower);
        lp.row_upper_.push_back(upper);
        ++lp.num_row_;
    }
};

HighsLp makeModel(const Graph &graph, int upperBound, Cancellation &cancellation) {
    const int edges = static_cast<int>(graph.edges.size());
    MatrixBuilder model(edges);
    model.lp.col_cost_.assign(edges, 1);
    model.lp.col_lower_.assign(edges, 0);
    model.lp.col_upper_.assign(edges, upperBound);

    for (const auto &requirement : graph.requirements) {
        cancellation.poll();
        if (requirement.size() == 1) {
            model.lp.col_lower_[requirement.front()] = 1;
            continue;
        }
        std::vector<std::pair<int, double>> terms;
        for (int edge : requirement) terms.emplace_back(edge, 1);
        model.row(terms, 1, kHighsInf);
    }
    for (size_t node = 0; node < graph.nodes.size(); ++node) {
        std::vector<std::pair<int, double>> terms;
        for (int edge : graph.outgoing[node]) terms.emplace_back(edge, 1);
        for (int edge : graph.incoming[node]) terms.emplace_back(edge, -1);
        // An Euler walk starts at node zero and may finish at any node.
        model.row(terms, node == 0 ? 0 : -1, node == 0 ? 1 : 0);
    }
    std::vector<std::pair<int, double>> total;
    for (int edge = 0; edge < edges; ++edge) total.emplace_back(edge, 1);
    model.row(total, 0, upperBound);

    model.lp.setMatrixDimensions();
    return std::move(model.lp);
}

// For one coverage requirement, redirect every edge that paints it to a
// virtual sink. A covering walk must reach the sink on its first such swipe.
// Thus every start-to-sink cut must have at least one traversal. Separate
// violated cuts with unit-demand max flow, even for fractional LP solutions.
// A set excluding the start has at least as many arrivals as departures.
// A unit edge crossing either way therefore forces at least one arrival.
// Redirecting a requirement edge to the sink can only increase this cut
// capacity. Contract the endpoints of every unit edge once per LP solution.
struct CoverageNetwork {
    struct Arc {
        int destination;
        int next;
    };
    const int sink;
    std::vector<int> component, first, parent, queue;
    std::vector<Arc> arcs;
    std::vector<double> initial, residual;

    int root(int node) {
        while (node != component[node]) {
            component[node] = component[component[node]];
            node = component[node];
        }
        return node;
    }

    CoverageNetwork(const Graph &graph, const std::vector<double> &values)
        : sink(static_cast<int>(graph.nodes.size())), component(sink), first(sink, -1),
          parent(sink + 1), arcs(2 * graph.edges.size()), initial(arcs.size()) {
        queue.reserve(sink);
        for (int node = 0; node < sink; ++node) component[node] = node;
        for (size_t i = 0; i < graph.edges.size(); ++i) {
            if (values[i] < 1 - kProofTolerance) continue;
            const auto &edge = graph.edges[i];
            const int a = root(edge.source), b = root(edge.destination);
            component[std::max(a, b)] = std::min(a, b); // Keep the start at zero.
        }
        for (int node = 0; node < sink; ++node) component[node] = root(node);
        for (int i = static_cast<int>(graph.edges.size()) - 1; i >= 0; --i) {
            const int from = component[graph.edges[i].source];
            const int to = component[graph.edges[i].destination];
            arcs[2 * i] = {to, first[from]};
            arcs[2 * i + 1] = {from, first[to]};
            if (values[i] <= 1e-9) continue;
            initial[2 * i] = values[i];
            if (from == to) continue;
            first[from] = 2 * i;
            first[to] = 2 * i + 1;
        }
    }

    // Redirect only these edges. A previously internal edge now leads to
    // the sink, so temporarily link it into the component's adjacency list.
    void reset(const std::vector<int> &requirement) {
        residual = initial;
        for (int edge : requirement) {
            auto &arc = arcs[2 * edge];
            const int from = arcs[2 * edge + 1].destination;
            if (arc.destination == from && initial[2 * edge] > 0) {
                arc.next = first[from];
                first[from] = 2 * edge;
            }
            arc.destination = sink;
        }
    }

    void restore(const Graph &graph, const std::vector<int> &requirement) {
        for (auto it = requirement.rbegin(); it != requirement.rend(); ++it) {
            const int edge = *it;
            auto &arc = arcs[2 * edge];
            arc.destination = component[graph.edges[edge].destination];
            if (arc.destination == arcs[2 * edge + 1].destination && initial[2 * edge] > 0)
                first[arc.destination] = arc.next;
        }
    }

    // On failure, parent marks the whole reachable side of the cut.
    bool search(bool backwards, const std::vector<int> &requirement) {
        const int goal = backwards ? 0 : sink;
        std::fill(parent.begin(), parent.end(), -1);
        queue.clear();
        if (backwards) {
            // The redirected edges are the sink's only incoming arcs.
            parent[sink] = 0;
            for (int edge : requirement) {
                const int from = arcs[2 * edge + 1].destination;
                if (parent[from] != -1 || residual[2 * edge] <= 1e-9) continue;
                parent[from] = 2 * edge + 1;
                if (from == 0) return true;
                queue.push_back(from);
            }
        } else {
            parent[0] = 0;
            queue.push_back(0);
        }
        for (size_t head = 0; head < queue.size(); ++head) {
            const int node = queue[head];
            for (int arc = first[node]; arc >= 0; arc = arcs[arc].next) {
                // Skip a redirected edge's reverse entry at its former stop.
                if (arcs[arc ^ 1].destination == sink) continue;
                const int next = arcs[arc].destination;
                if (parent[next] != -1 || residual[backwards ? arc ^ 1 : arc] <= 1e-9) continue;
                parent[next] = arc;
                if (next == goal) return true;
                queue.push_back(next);
            }
        }
        return false;
    }

    bool canDeliverUnit(const std::vector<int> &requirement, Cancellation &cancellation) {
        double remaining = 1;
        while (remaining > kProofTolerance) {
            if (!search(false, requirement)) return false;
            cancellation.poll();
            double amount = remaining;
            for (int node = sink; node != 0; node = arcs[parent[node] ^ 1].destination)
                amount = std::min(amount, residual[parent[node]]);
            for (int node = sink; node != 0; node = arcs[parent[node] ^ 1].destination) {
                residual[parent[node]] -= amount;
                residual[parent[node] ^ 1] += amount;
            }
            remaining -= amount;
        }
        return true;
    }

    // Include zero-valued edges too. A different feasible walk can cross
    // this boundary anywhere, including by painting the cell directly.
    void collectCut(bool backwards, const std::vector<double> &values,
                    std::set<std::vector<int>> &cuts) const {
        std::vector<int> cut;
        double capacity = 0;
        for (int edge = 0; edge < static_cast<int>(values.size()); ++edge) {
            const bool sourceSeen = parent[arcs[2 * edge + 1].destination] != -1;
            const bool destinationSeen = parent[arcs[2 * edge].destination] != -1;
            if (sourceSeen != backwards && destinationSeen == backwards) {
                cut.push_back(edge);
                capacity += values[edge];
            }
        }
        if (capacity < 1 - kProofTolerance) cuts.insert(std::move(cut));
    }
};

std::set<std::vector<int>> connectivityCuts(const Graph &graph,
                                            const std::vector<double> &values,
                                            Cancellation &cancellation) {
    CoverageNetwork network(graph, values);
    std::set<std::vector<int>> cuts;
    // Any unit flow to B also delivers a unit to every prerequisite A:
    // truncate each path in its decomposition at its first swipe painting A.
    for (size_t index : graph.independent) {
        cancellation.poll();
        const auto &requirement = graph.requirements[index];
        if (std::any_of(requirement.begin(), requirement.end(), [&](int edge) {
            return values[edge] >= 1 - kProofTolerance &&
                   network.component[graph.edges[edge].source] == 0;
        })) continue;
        network.reset(requirement);
        if (!network.canDeliverUnit(requirement, cancellation)) {
            network.collectCut(false, values, cuts);
            if (!network.search(true, requirement)) network.collectCut(true, values, cuts);
        }
        network.restore(graph, requirement);
    }
    // Every completing path has a first crossing of each cut. Its source
    // must be reachable without using any cut edge. Removing all other
    // terms strengthens the inequality while preserving every valid walk.
    if (cuts.empty()) return cuts;
    std::set<std::vector<int>> strengthened;
    std::vector<uint8_t> blocked(graph.edges.size());
    std::vector<uint8_t> seen(graph.nodes.size());
    std::vector<int> pending;
    for (const auto &cut : cuts) {
        cancellation.poll();
        for (int edge : cut) blocked[edge] = 1;
        std::fill(seen.begin(), seen.end(), 0);
        seen[0] = 1;
        pending.clear();
        pending.push_back(0);
        for (size_t i = 0; i < pending.size(); ++i) {
            for (int edge : graph.outgoing[pending[i]]) {
                const int next = graph.edges[edge].destination;
                if (blocked[edge] || seen[next]) continue;
                seen[next] = 1;
                pending.push_back(next);
            }
        }
        std::vector<int> firstEntry;
        for (int edge : cut) {
            if (seen[graph.edges[edge].source]) firstEntry.push_back(edge);
            blocked[edge] = 0;
        }
        strengthened.insert(std::move(firstEntry));
    }
    return strengthened;
}

bool reconstruct(const Graph &graph, const std::vector<double> &solution, int upperBound,
                 std::vector<uint8_t> &directions, Cancellation &cancellation) {
    if (solution.size() < graph.edges.size()) return false;
    std::vector<int> counts;
    int total = 0;
    for (size_t edge = 0; edge < graph.edges.size(); ++edge) {
        const double value = solution[edge];
        if (!std::isfinite(value) || value < -kProofTolerance || value > upperBound + kProofTolerance)
            return false;
        const int rounded = static_cast<int>(std::round(value));
        if (std::abs(value - rounded) > kProofTolerance) return false;
        total += rounded;
        if (total > upperBound) return false;
        counts.push_back(rounded);
    }

    // Hierholzer reconstruction retains multiplicities without expanding all
    // adjacency lists. Replay below also rejects any disconnected solution.
    std::vector<size_t> next(graph.nodes.size(), 0);
    std::vector<std::pair<int, int>> stack{{0, -1}};
    std::vector<int> reverseRoute;
    while (!stack.empty()) {
        cancellation.poll();
        const int node = stack.back().first;
        const auto &outgoing = graph.outgoing[node];
        while (next[node] < outgoing.size() && counts[outgoing[next[node]]] == 0) ++next[node];
        if (next[node] == outgoing.size()) {
            if (stack.back().second >= 0) reverseRoute.push_back(stack.back().second);
            stack.pop_back();
        } else {
            const int edge = outgoing[next[node]];
            --counts[edge];
            stack.emplace_back(graph.edges[edge].destination, edge);
        }
    }
    if (static_cast<int>(reverseRoute.size()) != total) return false;

    int position = 0;
    auto painted = graph.initiallyPainted;
    for (auto iterator = reverseRoute.rbegin(); iterator != reverseRoute.rend(); ++iterator) {
        cancellation.poll();
        const auto &edge = graph.edges[*iterator];
        if (edge.source != position) return false;
        position = edge.destination;
        for (int cell : edge.painted) painted[cell] = 1;
        directions.push_back(edge.direction);
    }
    return painted == graph.open;
}

bool addCuts(Highs &highs, const std::set<std::vector<int>> &cuts) {
    std::vector<HighsInt> starts, indices;
    for (const auto &cut : cuts) {
        starts.push_back(static_cast<HighsInt>(indices.size()));
        indices.insert(indices.end(), cut.begin(), cut.end());
    }
    const std::vector<double> lower(cuts.size(), 1), upper(cuts.size(), kHighsInf);
    const std::vector<double> coefficients(indices.size(), 1);
    return highs.addRows(static_cast<HighsInt>(cuts.size()), lower.data(), upper.data(),
                         static_cast<HighsInt>(indices.size()), starts.data(), indices.data(),
                         coefficients.data()) == HighsStatus::kOk;
}

// Dual simplex dictionary specialized to unit-cost swipes. Each row is
//     basic[i] = constant[i] + coefficients[i] * nonbasic.
// Initially edge counts are nonbasic and every inequality A*x >= b has
// a basic slack A*x - b. Adding a cut preserves dual feasibility, so only
// rows with a negative constant need repair. No artificial variables or
// separate feasibility phase are needed.
struct SwipeTableau {
    struct Inequality {
        std::vector<int> positive;
        std::vector<int> negative;
        int minimum;
    };

    const int edges;
    const int upperBound;
    std::vector<Inequality> inequalities;
    // Variables 0..<edges are counts, followed by one slack per inequality.
    // location[v] is its basic row or the bitwise complement of its column.
    std::vector<int> basic, nonbasic, location;
    std::vector<std::vector<double>> coefficients;
    std::vector<double> constant, cost;
    int remainingPivots = 4096;
    double objective = 0;

    SwipeTableau(int count, int limit)
        : edges(count), upperBound(limit), nonbasic(count), location(count), cost(count, 1) {
        for (int edge = 0; edge < edges; ++edge) {
            // Break equal-price pivots deterministically. At most 1024 edges
            // and 65,280 moves keep the total discount below 1/4 swipe.
            // certifiedBound always evaluates the original unit costs.
            cost[edge] -= (edge + 1) * 0x1p-28;
            nonbasic[edge] = edge;
            location[edge] = ~edge;
        }
    }

    int add(const std::vector<int> &positive, const std::vector<int> &negative, int minimum) {
        // Bound dense storage. The sparse HiGHS fallback has no such limit.
        if (inequalities.size() >= 1024) return -1;
        const int id = static_cast<int>(inequalities.size());
        inequalities.push_back({positive, negative, minimum});
        std::vector<double> row(edges);
        double value = -minimum;
        const auto include = [&](int edge, double sign) {
            const int index = location[edge];
            if (index < 0) {
                row[~index] += sign;
            } else {
                value += sign * constant[index];
                for (int j = 0; j < edges; ++j) row[j] += sign * coefficients[index][j];
            }
        };
        for (int edge : positive) include(edge, 1);
        for (int edge : negative) include(edge, -1);
        constant.push_back(value);
        coefficients.push_back(std::move(row));
        basic.push_back(edges + id);
        location.push_back(id);
        return id;
    }

    // Restore a branch's bound without discarding any connectivity cuts.
    // A basic slack shifts directly. For a nonbasic slack, substitute the
    // old slack = new slack + delta in every row of the current dictionary.
    void relax(int id, int minimum) {
        const int index = location[edges + id];
        const int delta = minimum - inequalities[id].minimum;
        inequalities[id].minimum = minimum;
        if (index >= 0) {
            constant[index] -= delta;
        } else {
            objective += delta * cost[~index];
            for (size_t i = 0; i < constant.size(); ++i)
                constant[i] += delta * coefficients[i][~index];
        }
    }

    // Treat the floating-point tableau only as a source of candidate prices.
    // For any nonnegative y and feasible walk with sum(x) <= U,
    // c*x >= y*b + U * min(0, min_j(c - y*A)_j).
    // Evaluate this on the original integer inequalities, independently of
    // the pivots. A failed pivot supplies prices for the same test with c=0.
    // Only a strictly positive bound on zero proves infeasibility.
    int certifiedBound(int failedRow = -1) const {
        constexpr int64_t scale = int64_t{1} << 30;
        std::vector<__int128> residual(edges, failedRow < 0 ? scale : 0);
        __int128 bound = 0;
        for (int row = 0; row < static_cast<int>(inequalities.size()); ++row) {
            const int index = location[edges + row];
            double price = 0;
            if (failedRow < 0) {
                if (index < 0) price = cost[~index];
            } else {
                price = index < 0 ? -coefficients[failedRow][~index] : (index == failedRow);
            }
            if (!std::isfinite(price) || price >= (1 << 20)) return -1;
            if (price <= 0) continue;
            // At most 1024 rows, 50-bit scaled prices and 16-bit bounds.
            const int64_t y = std::llround(price * scale);
            const auto &constraint = inequalities[row];
            bound += static_cast<__int128>(y) * constraint.minimum;
            for (int edge : constraint.positive) residual[edge] -= y;
            for (int edge : constraint.negative) residual[edge] += y;
        }
        const auto least = *std::min_element(residual.begin(), residual.end());
        if (least < 0) bound += least * upperBound;
        if (failedRow >= 0) return bound > 0 ? upperBound + 1 : -1;
        if (bound <= 0) return 0;
        return static_cast<int>(std::min<__int128>(upperBound + 1, (bound + scale - 1) / scale));
    }

    void pivot(int row, int column) {
        auto &entering = coefficients[row];
        const double factor = -1 / entering[column];
        entering[column] = -1;
        for (double &value : entering) value *= factor;
        constant[row] *= factor;
        const auto eliminate = [&](std::vector<double> &line, double weight) {
            line[column] = 0;
            for (int j = 0; j < edges; ++j) line[j] += weight * entering[j];
        };
        for (int i = 0; i < static_cast<int>(constant.size()); ++i) {
            if (i == row) continue;
            const double weight = coefficients[i][column];
            if (std::abs(weight) < 1e-11) continue;
            constant[i] += weight * constant[row];
            eliminate(coefficients[i], weight);
        }
        objective += cost[column] * constant[row];
        eliminate(cost, cost[column]);
        std::swap(basic[row], nonbasic[column]);
        location[basic[row]] = row;
        location[nonbasic[column]] = ~column;
    }

    // Estimate the cost of moving each fractional edge to either adjacent
    // integer. A nonbasic variable can change this edge by line[j] per unit
    // at reduced cost cost[j]. Favor a split with an expensive alternative
    // and try its cheaper side first. Prices guide ordering only.
    std::pair<int, bool> chooseBranch(const std::vector<double> &values) const {
        int split = -1;
        bool highFirst = false;
        double best = -1;
        for (int edge = 0; edge < edges; ++edge) {
            const double value = values[edge];
            if (std::abs(value - std::round(value)) <= kProofTolerance) continue;
            const auto &line = coefficients[location[edge]];
            double high = kHighsInf, low = kHighsInf;
            for (int j = 0; j < edges; ++j) {
                if (line[j] > 1e-8) high = std::min(high, cost[j] / line[j]);
                if (line[j] < -1e-8) low = std::min(low, -cost[j] / line[j]);
            }
            high *= std::ceil(value) - value;
            low *= value - std::floor(value);
            const double penalty = std::max(low, high);
            if (penalty > best) {
                best = penalty;
                highFirst = high <= low + 1e-8;
                split = edge;
            }
        }
        return {split, highFirst};
    }

    int optimize(Cancellation &cancellation, int limit) {
        bool checkedEarly = false;
        for (;;) {
            cancellation.poll();
            // A dual bound can rule out improvement even before the primal
            // solution is feasible. The estimate only triggers an exact check.
            if (!checkedEarly && objective > limit - 1 + kProofTolerance) {
                const int bound = certifiedBound();
                if (bound >= limit) return bound;
                checkedEarly = true;
            }
            // Repair the most negative basic variable at minimum cost per
            // unit. Prefer the larger pivot on ties for numerical stability.
            int row = -1;
            double worst = -1e-8;
            for (int i = 0; i < static_cast<int>(constant.size()); ++i) {
                if (constant[i] < worst) {
                    row = i;
                    worst = constant[i];
                }
            }
            if (row < 0) return certifiedBound();
            const auto &line = coefficients[row];
            int column = -1;
            double ratio = kHighsInf;
            for (int j = 0; j < edges; ++j) {
                if (line[j] <= 1e-8) continue;
                const double next = cost[j] / line[j];
                if (next < ratio - 1e-9 ||
                    (next < ratio + 1e-9 && (column < 0 || line[j] > line[column]))) {
                    ratio = next;
                    column = j;
                }
            }
            if (column < 0) return certifiedBound(row);
            if (remainingPivots-- == 0) return -1;
            pivot(row, column);
        }
    }
};

struct RouteSearch {
    const Graph &graph;
    Cancellation &cancellation;
    const int upperBound;
    std::vector<uint8_t> &best;
    SwipeTableau lp;
    int remainingRelaxations = 512;

    int incumbent() const {
        return best.empty() ? upperBound + 1 : static_cast<int>(best.size());
    }

    bool prove() {
        for (const auto &requirement : graph.requirements) {
            if (lp.add(requirement, {}, 1) < 0) return false;
        }
        // Net arrivals sum to zero. Lower bounds of -1 at the start and
        // zero elsewhere therefore imply the matching upper bounds too.
        for (size_t node = 0; node < graph.nodes.size(); ++node) {
            cancellation.poll();
            if (lp.add(graph.incoming[node], graph.outgoing[node], node == 0 ? -1 : 0) < 0)
                return false;
        }
        return explore(0);
    }

    bool explore(int depth) {
        if (depth >= 64) return false;
        while (remainingRelaxations > 0) {
            --remainingRelaxations;
            const int bound = lp.optimize(cancellation, incumbent());
            if (bound < 0) return false;
            if (bound >= incumbent()) return true;

            bool integral = true;
            std::vector<double> values(lp.edges);
            for (int edge = 0; edge < lp.edges; ++edge) {
                const int row = lp.location[edge];
                if (row < 0) continue;
                const double value = lp.constant[row];
                if (!std::isfinite(value) || value < -kProofTolerance ||
                    value > upperBound + kProofTolerance) return false;
                values[edge] = value;
                if (std::abs(value - std::round(value)) > kProofTolerance) integral = false;
            }
            if (integral) {
                std::vector<uint8_t> candidate;
                if (reconstruct(graph, values, upperBound, candidate, cancellation)) {
                    if (static_cast<int>(candidate.size()) != bound) return false;
                    best = std::move(candidate);
                    return true;
                }
            }
            const auto cuts = connectivityCuts(graph, values, cancellation);
            if (!cuts.empty()) {
                for (const auto &cut : cuts) {
                    if (lp.add(cut, {}, 1) < 0) return false;
                }
                continue;
            }
            if (integral) return false;
            const auto choice = lp.chooseBranch(values);
            const int split = choice.first;
            const bool highFirst = choice.second;
            if (split < 0) return false;

            // Partition all integer counts into x <= floor and x >= floor+1.
            // Relax each branch row back to a bound valid for the whole search.
            const int floor = static_cast<int>(std::floor(values[split]));
            const auto branch = [&](bool high) {
                const int id = high ? lp.add({split}, {}, floor + 1) : lp.add({}, {split}, -floor);
                if (id < 0 || !explore(depth + 1)) return false;
                lp.relax(id, high ? 0 : -upperBound);
                return true;
            };
            return branch(highFirst) && (incumbent() <= bound || branch(!highFirst));
        }
        return false;
    }
};

PrismOptimizerResult solve(int width, int height, const uint8_t *open, int start,
                           const uint8_t *initiallyPainted,
                           const uint8_t *hint, int hintCount, Cancellation &cancellation,
                           uint8_t *output, int capacity) {
    if (width < 1 || height < 1 || width > 16 || height > 16 || !open ||
        start < 0 || start >= width * height || hintCount < 0 ||
        (hintCount > 0 && !hint) || capacity < 0 || (capacity > 0 && !output))
        return failure(PrismOptimizerStatusInvalidInput);
    for (int cell = 0; cell < width * height; ++cell) {
        if (open[cell] > 1 || (initiallyPainted && initiallyPainted[cell] > open[cell]))
            return failure(PrismOptimizerStatusInvalidInput);
    }
    if (!open[start] || (initiallyPainted && !initiallyPainted[start]))
        return failure(PrismOptimizerStatusInvalidInput);
    cancellation.poll();
    Graph graph = makeGraph(width, height, open, start, initiallyPainted, cancellation);
    if (graph.remainingCount == 0) return {PrismOptimizerStatusOptimal, 0, 0, 0};
    if (graph.requirements.empty() || graph.requirements.front().empty())
        return failure(PrismOptimizerStatusInfeasible);

    graph.independent = independentRequirements(graph, cancellation);
    std::vector<int> smallRoute;
    bool smallInfeasible = false;
    if (solveSmallGraph(graph, smallRoute, smallInfeasible, cancellation)) {
        if (smallInfeasible) return failure(PrismOptimizerStatusInfeasible);
        std::vector<uint8_t> directions;
        for (int edge : smallRoute) directions.push_back(graph.edges[edge].direction);
        if (verifiedHint(graph, directions.data(), static_cast<int>(directions.size()),
                         cancellation) != smallRoute)
            return failure(PrismOptimizerStatusUnproven);
        const int minimum = static_cast<int>(directions.size());
        cancellation.poll();
        if (capacity < minimum)
            return {PrismOptimizerStatusInsufficientCapacity, -1, minimum, static_cast<double>(minimum)};
        std::copy(directions.begin(), directions.end(), output);
        return {PrismOptimizerStatusOptimal, minimum, minimum, static_cast<double>(minimum)};
    }

    auto route = verifiedHint(graph, hint, hintCount, cancellation);
    // One feasible greedy walk usually suffices. Retry other tie orders only
    // if no supplied or greedy route has established a finite incumbent.
    for (int offset = 0; offset < 4; ++offset) {
        auto candidate = greedyRoute(graph, offset, cancellation);
        if (!candidate.empty() && (route.empty() || candidate.size() < route.size()))
            route = std::move(candidate);
        if (!route.empty()) break;
    }
    // Without a valid hint, a shortest covering walk has at most R first-paint
    // events. Between consecutive events, delete repeated-position loops (they
    // paint nothing new): each segment then has at most N edges. N*R is a
    // finite, valid bound on some optimum, even on non-strongly-connected graphs.
    const int universalBound = static_cast<int>(graph.nodes.size()) * graph.remainingCount;
    int upperBound = route.empty() ? universalBound
        : std::min(universalBound, static_cast<int>(route.size()));

    std::vector<uint8_t> best;
    if (!route.empty() && static_cast<int>(route.size()) <= upperBound) {
        for (int edge : route) best.push_back(graph.edges[edge].direction);
    }
    // Release the dense dictionary before constructing the sparse fallback.
    const bool proved = RouteSearch{graph, cancellation, upperBound, best,
        SwipeTableau(static_cast<int>(graph.edges.size()), upperBound)}.prove();
    cancellation.poll();
    const int moves = static_cast<int>(best.size());
    if (proved) {
        if (best.empty()) return failure(PrismOptimizerStatusInfeasible);
        const auto replay = verifiedHint(graph, best.data(), moves, cancellation);
        if (static_cast<int>(replay.size()) != moves)
            return failure(PrismOptimizerStatusUnproven);
        cancellation.poll();
        if (capacity < moves)
            return {PrismOptimizerStatusInsufficientCapacity, -1, moves, static_cast<double>(moves)};
        std::copy(best.begin(), best.end(), output);
        return {PrismOptimizerStatusOptimal, moves, moves, static_cast<double>(moves)};
    }

    // Discard all branch restrictions. A shorter replayed route can still
    // tighten the global bound and warm-start the unrestricted MIP.
    if (moves > 0 && moves < upperBound) {
        auto improved = verifiedHint(graph, best.data(), moves, cancellation);
        if (!improved.empty()) {
            upperBound = static_cast<int>(improved.size());
            route = std::move(improved);
        }
    }

    Highs highs;
    const auto option = [&highs](const char *name, auto value) {
        return highs.setOptionValue(name, value) == HighsStatus::kOk;
    };
    if (!option("output_flag", false) || !option("log_to_console", false) ||
        !option("threads", 1) || !option("parallel", "off") ||
        !option("time_limit", kHighsInf) || !option("mip_max_nodes", kHighsIInf) ||
        !option("mip_rel_gap", 0.0) || !option("mip_abs_gap", 0.0) ||
        !option("mip_feasibility_tolerance", 1e-8) ||
        !option("primal_feasibility_tolerance", 1e-8) ||
        !option("dual_feasibility_tolerance", 1e-8))
        return failure(PrismOptimizerStatusInternalError);

    const HighsCallbackFunctionType callback = [](int, const std::string &,
        const HighsCallbackOutput *, HighsCallbackInput *input, void *context) {
        auto &token = *static_cast<Cancellation *>(context);
        if (input && token.check()) input->user_interrupt = true;
    };
    if (highs.setCallback(callback, &cancellation) != HighsStatus::kOk)
        return failure(PrismOptimizerStatusInternalError);
    for (const int callbackType : {kCallbackSimplexInterrupt, kCallbackIpmInterrupt, kCallbackMipInterrupt}) {
        if (highs.startCallback(callbackType) != HighsStatus::kOk)
            return failure(PrismOptimizerStatusInternalError);
    }

    cancellation.poll();
    if (highs.passModel(makeModel(graph, upperBound, cancellation)) != HighsStatus::kOk)
        return failure(PrismOptimizerStatusInternalError);
    HighsSolution warmStart;
    if (!route.empty() && static_cast<int>(route.size()) <= upperBound) {
        warmStart.col_value.assign(graph.edges.size(), 0);
        for (int edge : route) ++warmStart.col_value[edge];
        warmStart.value_valid = true;
    }

    // Strengthen the continuous relaxation first, reusing its simplex basis.
    // Integer optima can expose new disconnected cycles, so separate again
    // after each MIP solve. Every added row is valid for every covering walk.
    bool enforcingIntegrality = false;
    for (;;) {
        if (enforcingIntegrality && warmStart.value_valid &&
            highs.setSolution(warmStart) == HighsStatus::kError)
            return failure(PrismOptimizerStatusInternalError);
        cancellation.poll();
        const auto runStatus = highs.run();
        cancellation.poll();
        if (runStatus == HighsStatus::kError) return failure(PrismOptimizerStatusInternalError);
        if (highs.getModelStatus() == HighsModelStatus::kInfeasible)
            return failure(PrismOptimizerStatusInfeasible);
        const auto &solution = highs.getSolution();
        if (highs.getModelStatus() != HighsModelStatus::kOptimal || !solution.value_valid ||
            solution.col_value.size() != graph.edges.size() ||
            !std::all_of(solution.col_value.begin(), solution.col_value.end(),
                         [](double value) { return std::isfinite(value); }))
            return failure(PrismOptimizerStatusUnproven);

        const auto cuts = connectivityCuts(graph, solution.col_value, cancellation);
        if (cuts.empty()) {
            // With integral counts, every requirement now has a reachable
            // painting edge. Any disconnected cycles could be deleted while
            // retaining a covering walk, contradicting optimality.
            if (enforcingIntegrality) break;
            const std::vector<HighsVarType> types(graph.edges.size(), HighsVarType::kInteger);
            if (highs.changeColsIntegrality(0, static_cast<int>(types.size()) - 1, types.data())
                != HighsStatus::kOk)
                return failure(PrismOptimizerStatusInternalError);
            enforcingIntegrality = true;
            continue;
        }
        if (!addCuts(highs, cuts)) return failure(PrismOptimizerStatusInternalError);
    }

    std::vector<uint8_t> directions;
    if (!highs.getSolution().value_valid ||
        !reconstruct(graph, highs.getSolution().col_value, upperBound, directions, cancellation))
        return failure(PrismOptimizerStatusUnproven);
    const int minimum = static_cast<int>(directions.size());
    const auto &info = highs.getInfo();
    const double bound = info.mip_dual_bound;
    if (!std::isfinite(info.objective_function_value) || !std::isfinite(bound) ||
        std::abs(info.objective_function_value - minimum) > kProofTolerance ||
        bound > minimum + kProofTolerance ||
        std::ceil(bound - kProofTolerance) != minimum)
        return failure(PrismOptimizerStatusUnproven);
    cancellation.poll();
    if (capacity < minimum) return {PrismOptimizerStatusInsufficientCapacity, -1, minimum, bound};
    if (!directions.empty()) std::copy(directions.begin(), directions.end(), output);
    return {PrismOptimizerStatusOptimal, minimum, minimum, bound};
}

} // namespace

extern "C" PrismOptimizerResult PrismOptimizerSolve(
    int32_t width, int32_t height, const uint8_t *open_cells, int32_t start_index,
    const uint8_t *hint_directions, int32_t hint_count,
    PrismOptimizerCancelCallback cancel, void *context,
    uint8_t *route_out, int32_t route_capacity
) {
    try {
        Cancellation cancellation{cancel, context};
        return solve(width, height, open_cells, start_index, nullptr, hint_directions, hint_count,
                     cancellation, route_out, route_capacity);
    } catch (const Cancelled &) {
        return failure(PrismOptimizerStatusCancelled);
    } catch (...) {
        // Includes allocation failures. No C++ exception may cross into Swift.
        return failure(PrismOptimizerStatusInternalError);
    }
}

extern "C" PrismOptimizerResult PrismOptimizerSolveState(
    int32_t width, int32_t height, const uint8_t *open_cells, int32_t position_index,
    const uint8_t *painted_cells, const uint8_t *hint_directions, int32_t hint_count,
    PrismOptimizerCancelCallback cancel, void *context,
    uint8_t *route_out, int32_t route_capacity
) {
    if (!painted_cells) return failure(PrismOptimizerStatusInvalidInput);
    try {
        Cancellation cancellation{cancel, context};
        return solve(width, height, open_cells, position_index, painted_cells,
                     hint_directions, hint_count, cancellation, route_out, route_capacity);
    } catch (const Cancelled &) {
        return failure(PrismOptimizerStatusCancelled);
    } catch (...) {
        return failure(PrismOptimizerStatusInternalError);
    }
}
