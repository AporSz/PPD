//
// Created by apor on 11/15/26.
//

#ifndef HW5_QUEUE_H
#define HW5_QUEUE_H

struct Node {
    int ID;
    int grade;
    Node* next;
    ~Node() {
        delete next;
    }
};

class SolutionQueue {
private:
    Node* head;
    Node* tail;
public:
    SolutionQueue();
    [[nodiscard]] bool isEmpty() const;
    void add(int ID, int grade);
    Node pop();
    ~SolutionQueue();
};


#endif //HW5_QUEUE_H
