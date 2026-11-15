//
// Created by apor on 11/15/26.
//

#ifndef HW5_QUEUE_H
#define HW5_QUEUE_H

struct Node {
    int ID;
    int grade;
    Node* next;
};

class Queue {
private:
    Node* head;
    Node* tail;
public:
    Queue();
    bool isEmpty();
    void add(int ID, int grade);
    ~Queue()=default;
};


#endif //HW5_QUEUE_H
