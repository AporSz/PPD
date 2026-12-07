//
// Created by apor on 11/15/26.
//

#ifndef HW5_QUEUE_H
#define HW5_QUEUE_H

#define SENTINEL_ID (-1)
#define SENTINEL_GRADE (-10)

#include <array>
#include <mutex>
#include <set>

using namespace std;

struct Node {
    int ID;
    int grade;
    Node* next;
    ~Node() {
        delete next;
    }
    mutex m;
};

class SolutionQueue {
private:
    Node* head;
    Node* tail;

    set<int> ai_list;
    mutex ai_mutex;
    array<mutex, 300> id_mutex;
public:
    SolutionQueue();
    [[nodiscard]] bool isEmpty();
    void add(int ID, int grade);
    pair<int, int> pop();
    ~SolutionQueue();
    set<int> getAiList();
};


#endif //HW5_QUEUE_H
